import Foundation
import VaultKit

/// What reading a filter's text takes from the vault: the properties it has, and how its tags
/// are nested.
public struct FilterVocabulary: Sendable {
    /// In lower case.
    public var properties: Set<String>
    public var tree: TopicTree

    public init(properties: Set<String>, tree: TopicTree) { (self.properties, self.tree) = (properties, tree) }

    public func isProperty(_ name: String) -> Bool { properties.contains(name.lowercased()) }

    /// A filter's text, read as this vault has it. (A tag takes in those nested in it.)
    public func read(_ text: String) -> FilterText {
        FilterText(text, nested: { property, value in
            property.lowercased() == TopicTree.property ? tree.nested(in: value) : []
        }) { isProperty($0) }
    }
}

extension Sequence<Note> {
    /// Those in a folder, and in the folders inside it, which is where filtering looks: all of
    /// them for "".
    public func inside(_ folder: String) -> [Note] {
        guard !folder.isEmpty else { return Array(self) }
        let prefix = folder + "/"
        return filter { $0.id.hasPrefix(prefix) }
    }
}

extension FilterText {
    /// Whether a note is as asked: unread (true), or marked read (false).
    public static func isShown(_ look: NoteKinds.ListLook?, unread: Bool) -> Bool {
        unread ? look?.isUnread == true : look?.readProperty != nil && look?.isUnread != true
    }

    /// Those of these notes that meet this filter, given what the index found for its terms
    /// (`matching`; nil with none) and with its words in them (`worded`). `onlyUnread` applies
    /// unless the filter says which itself.
    public func meeting(_ notes: [Note], matching: Set<Note.ID>?, worded: Set<Note.ID>, looks: [Note.ID: NoteKinds.ListLook], onlyUnread: Bool = false) -> [Note] {
        let unread = unread ?? (onlyUnread ? true : nil)
        return notes.filter { note in
            if let matching, !matching.contains(note.id) { return false }
            guard matchesTitle(note.title) || worded.contains(note.id) else { return false }
            return unread.map { Self.isShown(looks[note.id], unread: $0) } ?? true
        }
    }
}

/// A list being filtered: the notes looked through, the terms and words that narrow them, and
/// what's known of the vault. For asking which notes are left, and what else could be picked.
public struct NoteFiltering: Sendable {
    /// For a folder, with those in the folders inside it (see `inside`).
    public var notes: [Note]
    public var terms: FilterTerms
    /// What's in the search field, not yet a term.
    public var typed: String
    public var onlyUnread: Bool
    public var looks: [Note.ID: NoteKinds.ListLook]
    /// The tags in each note's properties.
    public var tagsByNote: [Note.ID: [String]]
    public var vocabulary: FilterVocabulary

    public init(notes: [Note], terms: FilterTerms, typed: String = "", onlyUnread: Bool = false, looks: [Note.ID: NoteKinds.ListLook] = [:],
                tagsByNote: [Note.ID: [String]] = [:], vocabulary: FilterVocabulary) {
        (self.notes, self.terms, self.typed, self.onlyUnread) = (notes, terms, typed, onlyUnread)
        (self.looks, self.tagsByNote, self.vocabulary) = (looks, tagsByNote, vocabulary)
    }

    /// The notes left, in the order given. Nil if the index can't say.
    public func left(in index: SearchIndex) async -> [Note]? { await left(by: terms.terms, in: index) }

    private func left(by terms: [String], in index: SearchIndex) async -> [Note]? {
        let filter = vocabulary.read((terms + [typed]).joined(separator: " "))
        var worded: Set<Note.ID> = [], matching: Set<Note.ID>?
        if let text = filter.text {
            guard let found = try? await index.notes(matching: NoteQuery([text], sort: [])) else { return nil }
            worded = Set(found)
        }
        if !filter.filters.isEmpty {
            guard let found = try? await index.notes(matching: NoteQuery(filter.filters, sort: [])) else { return nil }
            matching = Set(found)
        }
        return filter.meeting(notes, matching: matching, worded: worded, looks: looks, onlyUnread: onlyUnread)
    }

    /// A property's values among the notes the other filters leave, with how many each would
    /// show. What's picked is always among them, even where nothing's found.
    public func choices(of property: String, in index: SearchIndex) async -> FilterChoices? {
        let own = terms.picks(of: property)
        guard let left = await left(by: terms.terms.filter { !own.contains($0) }, in: index)?.map(\.id) else { return nil }
        let has = FilterText("has:" + property.lowercased()) { _ in true }
        guard let facets = try? await index.facets(of: left, only: property),
              let having = try? await index.notes(matching: NoteQuery(has.filters, sort: [])) else { return nil }
        let ids = Set(having)
        var values = facets.property(property)?.values ?? []
        var without = left.count { !ids.contains($0) }
        let offersWithout = without > 0 || terms.contains(FilterText.term(without: property))
        var counted = left
        // Where a note must have every value, each narrows what's left to add to it.
        let narrows = terms.matchesAll(of: property) && !own.isEmpty
        let tree = vocabulary.tree, isNested = property.lowercased() == TopicTree.property && !tree.isEmpty
        if narrows {
            guard let narrowed = await self.left(in: index)?.map(\.id) else { return nil }
            var counts: [String: Int] = [:]
            if isNested {
                // Known already, for the tags' tree: much quicker than asking.
                for id in narrowed { for tag in Set((tagsByNote[id] ?? []).map { $0.lowercased() }) { counts[tag, default: 0] += 1 } }
            } else {
                guard let found = try? await index.facets(of: narrowed, only: property) else { return nil }
                counts = Dictionary((found.property(property)?.values ?? []).map { ($0.value.lowercased(), $0.count) }) { a, _ in a }
            }
            for at in values.indices { values[at].count = counts[values[at].value.lowercased()] ?? 0 }
            without = narrowed.count { !ids.contains($0) }
            counted = narrowed
        }
        let picked = terms.values(of: property)
        for value in picked where !values.contains(where: { $0.value.caseInsensitiveCompare(value) == .orderedSame }) {
            values.append(FilterFacets.Value(value: value, count: 0))
        }
        var choices = FilterChoices(property: property, values: values, without: without, offersWithout: offersWithout)
        if isNested {
            var counts = tree.counts(ofNotes: counted.lazy.compactMap { tagsByNote[$0] })
            // A tag above one picked takes its place, so it widens what's left, not narrows it:
            // counted among what the terms that would stay leave, asked once for all it's true of.
            if narrows {
                var widening: [[String]: [String]] = [:]
                for tag in Set(picked.flatMap { tree.above($0) }.map { $0.lowercased() }) {
                    let term = FilterText.term(property: property, is: tag)
                    guard !terms.contains(term) else { continue }
                    var widened = terms
                    widened.pick(tag, of: property, adding: true, tree: tree)
                    widening[widened.terms.filter { $0 != term }, default: []].append(tag)
                }
                for (staying, tags) in widening {
                    var wider = left
                    if staying.contains(where: { own.contains($0) }) {
                        guard let found = await self.left(by: staying, in: index) else { return nil }
                        wider = found.map(\.id)
                    }
                    let found = tree.counts(ofNotes: wider.lazy.compactMap { tagsByNote[$0] })
                    for tag in tags { counts[tag] = found[tag] ?? 0 }
                }
            }
            choices.nestedCounts = counts
        }
        return choices
    }
}

/// What a property's notes can be filtered by (see `NoteFiltering.choices`).
public struct FilterChoices: Equatable, Sendable {
    /// One to pick.
    public struct Row: Identifiable, Equatable, Sendable {
        /// Nil for not having the property.
        public var value: String?
        public var label: String
        /// How many notes it would show.
        public var count: Int
        /// The tag it's part of.
        public var place: String?
        public var id: String { value.map { "=" + $0.lowercased() } ?? "none" }

        public init(value: String?, label: String, count: Int, place: String? = nil) {
            (self.value, self.label, self.count, self.place) = (value, label, count, place)
        }
    }

    public var property: String
    public var values: [FilterFacets.Value]
    /// How many notes don't have it.
    public var without: Int
    /// Whether that's listed: kept once it has been.
    public var offersWithout: Bool
    /// For tags: how many each would show, in lower case, with those nested in it.
    public var nestedCounts: [String: Int]?

    public init(property: String, values: [FilterFacets.Value], without: Int, offersWithout: Bool, nestedCounts: [String: Int]? = nil) {
        (self.property, self.values, self.without) = (property, values, without)
        (self.offersWithout, self.nestedCounts) = (offersWithout, nestedCounts)
    }

    /// All there is to pick besides what's picked, the most used first. Tags are a flat list,
    /// those inside one that's picked among them: picking one narrows to it.
    public func rows(besides terms: FilterTerms, tree: TopicTree) -> [Row] {
        let picked = Set(terms.values(of: property).map { $0.lowercased() })
        var rows: [Row]
        if let counts = nestedCounts {
            var seen: Set<String> = []
            rows = (tree.names + values.map(\.value)).compactMap { name in
                let low = name.lowercased(), count = counts[low] ?? 0
                guard count > 0, seen.insert(low).inserted else { return nil }
                return Row(value: name, label: name, count: count, place: tree.parent(of: name))
            }
        } else {
            rows = values.map { Row(value: $0.value, label: $0.value, count: $0.count) }
        }
        rows = rows.filter { row in !picked.contains(row.value?.lowercased() ?? "") && row.count > 0 }
        rows.sort { $0.count != $1.count ? $0.count > $1.count : $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        // Having none can't go with having one.
        if offersWithout, terms.picks(of: property).isEmpty { rows.append(Row(value: nil, label: "No " + property.lowercased(), count: without)) }
        return rows
    }

    /// The rows with every word typed in their names; those that start with it first ("so" is
    /// soup before it's miso).
    public static func matching(_ typed: String, in rows: [Row]) -> [Row] {
        let words = typed.lowercased().split(separator: " ")
        guard !words.isEmpty else { return rows }
        let start = words.joined(separator: " ")
        let matches = rows.filter { row in words.allSatisfy { row.label.lowercased().contains($0) } }
        return matches.filter { $0.label.lowercased().hasPrefix(start) } + matches.filter { !$0.label.lowercased().hasPrefix(start) }
    }
}

// MARK: Which properties to offer

extension FilterFacets {
    /// How many properties are offered at most: three, Unread counting as one.
    public static func mostOffered(withUnread: Bool) -> Int { withUnread ? 2 : 3 }

    /// Point's own choice for these notes, given the last (`kept`). Nil while nothing's known
    /// of them, as when the vault's still being read: the last choice stands.
    public func picks(among noteCount: Int, limit: Int, keeping kept: [String]) -> [String]? {
        guard noteCount > 0, !properties.isEmpty else { return nil }
        return goodFilters(among: noteCount, limit: limit, keeping: kept)
    }

    /// Those that can be chosen to show, for "Filters Shown Here": with a value more than one
    /// note has.
    public var choosable: [Property] {
        properties.filter { property in FilterText.canWrite(property: property.name) && property.values.contains { $0.count > 1 } }
    }
}

extension SidebarSettings {
    /// The properties to filter a folder's notes by ("" for every note; nil for a place with no
    /// settings of its own, such as a tag's): those chosen for it, else Point's (`picks`).
    /// (Those two are asked for only if they're needed: this is, on every redraw.)
    public func offeredFilters(in folder: String?, picks: @autoclosure () -> [String], limit: @autoclosure () -> Int) -> [String] {
        if let chosen = folder.flatMap({ folders[$0]?.filters }) { return Array(chosen.prefix(3)) }
        return Array(picks().prefix(limit()))
    }

    /// Shows a property in a folder's row, or stops: the choice then stands instead of Point's.
    /// `offered` is what's there now. With three there, the last gives way.
    public mutating func setOffered(_ property: String, _ shown: Bool, in folder: String, offered: [String]) {
        var chosen = offered.filter { $0.caseInsensitiveCompare(property) != .orderedSame }
        if shown { chosen = Array(chosen.prefix(2)) + [property] }
        setLook(of: folder) { $0.filters = chosen }
    }

    /// Back to Point's own choice.
    public mutating func resetOffered(in folder: String) { setLook(of: folder) { $0.filters = nil } }
}
