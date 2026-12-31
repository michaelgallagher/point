import Foundation
import VaultKit

/// What some notes have to filter by: their tags and their properties' values, each with how
/// many of the notes have it, most first. What a list's filter suggests and its menu offers,
/// so neither offers what would leave nothing.
public struct FilterFacets: Equatable, Sendable {
    public struct Property: Equatable, Sendable {
        /// As most of the notes spell it.
        public var name: String
        /// How many of the notes have it, with or without a value.
        public var noteCount: Int
        /// Each value as a list shows it (a link by its name), once whatever its case.
        public var values: [Value]
        /// The values more than one of the notes has: filtering by any other finds a single
        /// note, which a search for its words finds anyway. (Titles, addresses and summaries
        /// are nearly all left out by this.)
        public var sharedValues: ArraySlice<Value> { values.prefix { $0.count > 1 } }
    }

    public struct Value: Equatable, Sendable {
        public var value: String
        public var count: Int

        public init(value: String, count: Int) {
            self.value = value
            self.count = count
        }
    }

    public var properties: [Property]
    public var tags: [Value]

    public init(properties: [Property] = [], tags: [Value] = []) {
        self.properties = properties
        self.tags = tags
    }

    /// The tags more than one of the notes has (see `Property.sharedValues`).
    public var sharedTags: ArraySlice<Value> { tags.prefix { $0.count > 1 } }

    public func property(_ name: String) -> Property? {
        properties.first { $0.name.lowercased() == name.lowercased() }
    }
}

extension FilterFacets {
    /// The properties worth filtering these notes by, best first (at most `limit`): many of the
    /// notes have one, its values repeat, and no one value takes in nearly all of them. Dates,
    /// numbers, links and prose fail on their values, which differ note by note, or don't read
    /// as things to pick. `keeping` stay, in their order, while they're still any use, so a
    /// row of filters doesn't change as notes come and go.
    public func goodFilters(among noteCount: Int, limit: Int = 3, keeping kept: [String] = []) -> [String] {
        guard noteCount >= 8, limit > 0 else { return [] }
        func coverage(_ property: Property) -> Double {
            // A note may give several values, so this is at most how many have it.
            Double(min(property.noteCount, property.values.reduce(0) { $0 + $1.count })) / Double(noteCount)
        }
        func isGood(_ property: Property, leastCoverage: Double) -> Bool {
            let given = property.values.reduce(0) { $0 + $1.count }
            guard FilterText.canWrite(property: property.name), property.values.count >= 2, coverage(property) >= leastCoverage,
                  Double(given) / Double(property.values.count) >= 2,
                  Double(property.values[0].count) <= Double(given) * 0.9 else { return false }
            let numbers = property.values.reduce(0) { $0 + (Self.isNumberOrDate($1.value) ? $1.count : 0) }
            return numbers * 2 < given
        }
        let staying = kept.filter { name in property(name).map { isGood($0, leastCoverage: 0.15) } ?? false }
        let found = properties.filter { property in
            isGood(property, leastCoverage: 0.25) && !staying.contains { $0.caseInsensitiveCompare(property.name) == .orderedSame }
        }.sorted { coverage($0) > coverage($1) }.map(\.name)
        return Array((staying + found).prefix(limit))
    }

    /// `2026`, `3.5`, `2026-12-22`, `true`: nothing to look for by name.
    private static func isNumberOrDate(_ value: String) -> Bool {
        ["true", "false"].contains(value.lowercased()) || value.allSatisfy { $0.isNumber || "-/.:, T".contains($0) }
    }
}

extension SearchIndex {
    /// The tags and property values of these notes (all the vault's when nil); or with `only`,
    /// that property's values and nothing else, which is much quicker.
    public func facets(of ids: [Note.ID]?, only property: String? = nil) throws -> FilterFacets {
        let only = property?.lowercased()
        var names: [String: [String: Int]] = [:]          // lowered: spelling: notes
        var values: [String: [String: (shown: String, count: Int, best: Int)]] = [:]
        var tags: [String: (tag: String, count: Int)] = [:]
        func add(_ where: String, _ bindings: [Any?]) throws {
            // (With "+", so SQLite goes by the notes named: by the property, it would go through
            // everyone's values of it again for each batch.)
            func among(_ column: String) -> String { only == nil ? `where` : `where`.isEmpty ? "WHERE \(column) = ?" : `where` + " AND +\(column) = ?" }
            let named = bindings + (only.map { [$0] } ?? [])
            for row in try db.query("SELECT p.lowered, p.name, COUNT(*) FROM property_names p JOIN notes n ON n.row = p.note \(among("p.lowered")) GROUP BY p.lowered, p.name", named) {
                names[row[0] as! String, default: [:]][row[1] as! String, default: 0] += row[2] as! Int
            }
            for row in try db.query("SELECT v.name, v.value, COUNT(DISTINCT v.note) FROM property_values v JOIN notes n ON n.row = v.note \(among("v.name")) \(among("v.name").isEmpty ? "WHERE" : "AND") length(v.value) <= 80 GROUP BY v.name, v.value", named) {
                let name = row[0] as! String, count = row[2] as! Int
                let shown = NoteKinds.shownValue(row[1] as! String)
                guard !shown.isEmpty else { continue }
                let key = shown.lowercased()
                var entry = values[name, default: [:]][key] ?? (shown, 0, 0)
                if count > entry.best { (entry.shown, entry.best) = (shown, count) }
                entry.count += count
                values[name, default: [:]][key] = entry
            }
            guard only == nil else { return }
            for row in try db.query("SELECT t.lowered, MIN(t.tag), COUNT(DISTINCT t.note) FROM tags t JOIN notes n ON n.row = t.note \(`where`) GROUP BY t.lowered", bindings) {
                let key = row[0] as! String
                tags[key] = (tags[key]?.tag ?? row[1] as! String, (tags[key]?.count ?? 0) + (row[2] as! Int))
            }
        }
        if let ids {
            // In batches, within SQLite's limit on bindings. The batches share no notes, so
            // their counts add up.
            for start in stride(from: 0, to: ids.count, by: 400) {
                let batch = Array(ids[start..<min(start + 400, ids.count)])
                try add("WHERE n.id IN (\(batch.map { _ in "?" }.joined(separator: ",")))", batch)
            }
        } else {
            try add("", [])
        }
        func sorted(_ list: [FilterFacets.Value]) -> [FilterFacets.Value] {
            list.sorted { $0.count != $1.count ? $0.count > $1.count : $0.value.localizedStandardCompare($1.value) == .orderedAscending }
        }
        var properties: [FilterFacets.Property] = []
        for (lowered, spellings) in names {
            let best = spellings.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            let shown: [FilterFacets.Value] = (values[lowered] ?? [:]).values.map { FilterFacets.Value(value: $0.shown, count: $0.count) }
            let noteCount: Int = spellings.values.reduce(0, +)
            properties.append(FilterFacets.Property(name: best[0].key, noteCount: noteCount, values: sorted(shown)))
        }
        properties.sort { $0.noteCount != $1.noteCount ? $0.noteCount > $1.noteCount : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return FilterFacets(properties: properties, tags: sorted(tags.values.map { FilterFacets.Value(value: $0.tag, count: $0.count) }))
    }
}
