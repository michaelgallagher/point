import Foundation

/// The terms filtering a list (see `FilterText`), and how they change as values are picked,
/// added and taken away. The same on the Mac and the iPhone.
///
/// A tag and one nested in it are never both picked: the one inside is found by the other
/// already, so picking it as well would change nothing. Picking either puts it in the other's
/// place: the one inside narrows to it, the one above goes back to the whole of it. Only
/// picking does that. Terms that hold both already, as a filter saved before this could, are
/// read as they are and left so until one of the two is picked.
public struct FilterTerms: Equatable, Sendable {
    /// Each as written (`#work`, `status=draft`), in the order they were added.
    public var terms: [String] {
        didSet {
            let settled = FilterText.settled(terms, after: oldValue)
            if settled != terms { terms = settled }
        }
    }

    public init(_ terms: [String] = []) { self.terms = terms }

    // MARK: Asking

    /// Whether this term is there, whatever its case (`topics=design` is `topics=Design`).
    public func contains(_ term: String) -> Bool { terms.contains { Self.same($0, term) } }

    /// The terms that pick values of a property, or not having it. (A tag typed, `#soup`, is
    /// one of `tags` too.)
    public func picks(of property: String) -> [String] {
        terms.filter { FilterText.picked($0)?.property == property.lowercased() }
    }

    /// The values picked of a property.
    public func values(of property: String) -> [String] { picks(of: property).compactMap { FilterText.picked($0)?.value } }

    /// Whether a note must have every value picked of a property, not just one of them.
    public func matchesAll(of property: String) -> Bool { contains(FilterText.term(matchingAll: property)) }

    /// Whether any or all is worth asking: of a property some of these notes have several values
    /// of, and always of tags. (A note has one type, `kindProperty`, and one status.)
    public func offersMatchingAll(of property: String, kindProperty: String, facets: FilterFacets?) -> Bool {
        if matchesAll(of: property) || property.lowercased() == TopicTree.property { return true }
        guard property.lowercased() != kindProperty.lowercased(), let found = facets?.property(property) else { return false }
        return found.values.reduce(0) { $0 + $1.count } > found.noteCount
    }

    // MARK: Changing

    /// Filters by one value (nil: by not having the property), instead of any other, or with
    /// `adding`, as well as them. Picked again, it's taken away.
    public mutating func pick(_ value: String?, of property: String, adding: Bool, tree: TopicTree) {
        let term = value.map { FilterText.term(property: property, is: $0) } ?? FilterText.term(without: property)
        let current = picks(of: property)
        if contains(term) {
            terms.removeAll { adding ? Self.same($0, term) : current.contains($0) }
            return
        }
        // Having no value can't go with having one.
        let replaces = !adding || value == nil || current.contains { FilterText.picked($0)?.value == nil }
        put(term, inPlaceOf: replaces ? current : overlapping(term, tree: tree))
    }

    /// Adds a term, unless it's there already; its opposite (`#work` for `-#work`) gives way to it.
    public mutating func add(_ term: String, tree: TopicTree) {
        let opposite = FilterText.toggled(term)
        terms.removeAll { Self.same($0, opposite) }
        if !contains(term) { put(term, inPlaceOf: overlapping(term, tree: tree)) }
    }

    /// Adds a term, or takes it away if it's there.
    public mutating func toggle(_ term: String, tree: TopicTree) {
        if contains(term) { terms.removeAll { Self.same($0, term) } } else { add(term, tree: tree) }
    }

    /// Turns a term round, where it is: leaves out what it finds, or includes it again.
    public mutating func turnRound(_ term: String, tree: TopicTree) {
        guard terms.contains(term) else { return }
        let turned = FilterText.toggled(term)
        put(turned, inPlaceOf: [term] + overlapping(turned, tree: tree), at: term)
    }

    /// Takes away one term, as written.
    public mutating func remove(_ term: String) { terms.removeAll { $0 == term } }

    /// Takes away what filters by a property.
    public mutating func clear(_ property: String) {
        let own = Set(picks(of: property))
        terms.removeAll { own.contains($0) }
    }

    public mutating func setMatchesAll(_ all: Bool, of property: String) {
        guard all != matchesAll(of: property) else { return }
        let term = FilterText.term(matchingAll: property)
        if all { terms.append(term) } else { terms.removeAll { Self.same($0, term) } }
    }

    private static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    /// Puts a term where the first of some others was (or where `place` was), so the terms keep
    /// their order, and takes those away; at the end if there are none.
    private mutating func put(_ term: String, inPlaceOf others: [String], at place: String? = nil) {
        guard let index = terms.firstIndex(where: { place == nil ? others.contains($0) : $0 == place }) else { return terms.append(term) }
        var changed = terms
        changed[index] = term
        terms = changed.enumerated().filter { $0.offset == index || !others.contains($0.element) }.map(\.element)
    }

    // MARK: Nested tags

    /// The tags picked that this one is inside, or that are inside it.
    private func overlapping(_ term: String, tree: TopicTree) -> [String] {
        guard FilterText.picked(term)?.property == TopicTree.property else { return [] }
        return picks(of: TopicTree.property).filter { Self.isTag($0, inside: term, tree: tree) || Self.isTag(term, inside: $0, tree: tree) }
    }

    /// Whether a term's tag is nested in another's, at any depth: in the vault's tree, or by a
    /// slash (`work/point`), which only a tag written `#work` takes in.
    private static func isTag(_ inner: String, inside outer: String, tree: TopicTree) -> Bool {
        guard let innerTag = FilterText.picked(inner)?.value?.lowercased(), let outerTag = FilterText.picked(outer)?.value?.lowercased(),
              innerTag != outerTag else { return false }
        if tree.above(innerTag).contains(where: { $0.lowercased() == outerTag }) { return true }
        guard outer.hasPrefix("#"), innerTag.contains("/") else { return false }
        return ([outerTag] + tree.nested(in: outerTag)).contains { innerTag.hasPrefix($0.lowercased() + "/") }
    }
}
