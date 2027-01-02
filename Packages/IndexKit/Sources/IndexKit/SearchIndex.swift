import Foundation
import MarkdownKit
import VaultKit

/// A note found by search.
public struct SearchResult: Sendable, Identifiable, Equatable {
    public let id: Note.ID
    public let title: String
    /// A short piece of matching text, with each match between `SearchResult.matchStart`
    /// and `SearchResult.matchEnd`. Nil when only the title matched.
    public let snippet: String?
    public let matchedTitle: Bool

    public static let matchStart: Character = "\u{2}"
    public static let matchEnd: Character = "\u{3}"
}

/// A note that links to another.
public struct Backlink: Sendable, Identifiable, Equatable {
    public let noteID: Note.ID
    public let title: String
    /// The line the link is on, without Markdown markers.
    public let context: String
    /// Where the link is in that note's text (UTF-16 offsets): its target, or the whole link.
    public var range = NSRange(location: NSNotFound, length: 0)
    /// The properties it links from (`author`, `people`), as written; none if only from its
    /// text. What it is to the note: written by them, about it, with them.
    public var properties: [String] = []
    /// What kind of note it is: its `type`.
    public var type: String?
    /// When it was: its `date`, `published` or `saved` property, else when it was created.
    public var date: Date?
    public var id: Note.ID { noteID }
}

/// A note mentioning another by name without linking to it.
public struct Mention: Sendable, Identifiable, Equatable {
    public let noteID: Note.ID
    public let title: String
    /// Where the mention is in that note's text (UTF-16 offsets).
    public let range: NSRange
    /// The mention as written, which may differ in case from the title.
    public let matched: String
    public let context: String
    public var id: String { "\(noteID)@\(range.location)" }

    /// The mentioning note's text with this mention turned into a link to `title`, or nil if
    /// the text has changed since the mention was found.
    public func linking(in text: String, to title: String) -> String? {
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length, ns.substring(with: range) == matched else { return nil }
        let link = matched == title ? "[[\(title)]]" : "[[\(title)|\(matched)]]"
        return ns.replacingCharacters(in: range, with: link)
    }
}

/// The vault's search index: full-text search that forgives typos and partial words,
/// plus tags and links, kept in a SQLite file outside the vault.
public actor SearchIndex {
    // 8: typed property values, kinds of link, folders and dates, for queries. 9: files' sizes.
    // 10: the day in a note's name, for one that gives no `date`.
    // 11: tags after an opening parenthesis.
    static let schemaVersion = "11"

    let db: Database
    /// Notes the last update couldn't read: kept as they were last indexed (or by title only,
    /// if new), and tried again by the next update.
    public private(set) var unreadableNotes: [Note.ID] = []
    /// Titles for fuzzy matching, kept in memory.
    private var titles: [TitleEntry] = []
    private struct TitleEntry { let row: Int; let id: Note.ID; let title: String; let matching: Fuzzy.Title }

    /// Opens the index at `url`, or an in-memory one when nil. An index from an older
    /// version of Point is rebuilt from scratch.
    public init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let db = try Database(url: url)
        self.db = db
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")
        try db.execute("CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT)")
        let version = try db.query("SELECT value FROM meta WHERE key = 'version'").first?.first as? String
        // All or nothing: stopped halfway, it would have the new columns but the old version.
        try db.transaction {
            // Added in place, not from scratch, so a note iCloud has taken off the device keeps
            // what's known of it.
            if version == "8" || version == "9" {
                // No size matches, so every note that's here is read again.
                if version == "8" { try db.execute("ALTER TABLE notes ADD COLUMN size INTEGER NOT NULL DEFAULT -1") }
                try db.execute("ALTER TABLE property_values ADD COLUMN derived INTEGER NOT NULL DEFAULT 0")
            } else if version != "10", version != Self.schemaVersion {
                try db.execute("""
                    DROP TABLE IF EXISTS notes; DROP TABLE IF EXISTS words; DROP TABLE IF EXISTS grams;
                    DROP TABLE IF EXISTS vocab; DROP TABLE IF EXISTS tags; DROP TABLE IF EXISTS links;
                    DROP TABLE IF EXISTS spelled; DROP TABLE IF EXISTS spellings; DROP TABLE IF EXISTS property_names;
                    DROP TABLE IF EXISTS property_values;
                    """)
            }
            try db.execute("""
                CREATE TABLE IF NOT EXISTS notes(row INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL, title TEXT NOT NULL, modified REAL NOT NULL, body TEXT NOT NULL, properties TEXT NOT NULL, folder TEXT NOT NULL, created REAL NOT NULL, edited REAL NOT NULL, size INTEGER NOT NULL DEFAULT -1);
                CREATE INDEX IF NOT EXISTS notes_folder ON notes(folder);
                CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(title, body, properties, content = 'notes', content_rowid = 'row', tokenize = 'porter unicode61 remove_diacritics 2');
                CREATE VIRTUAL TABLE IF NOT EXISTS grams USING fts5(title, body, properties, content = 'notes', content_rowid = 'row', tokenize = 'trigram');
                CREATE VIRTUAL TABLE IF NOT EXISTS vocab USING fts5vocab(words, 'row');
                CREATE VIRTUAL TABLE IF NOT EXISTS spelled USING fts5(title, body, properties, content = 'notes', content_rowid = 'row', detail = none, tokenize = 'unicode61 remove_diacritics 2');
                CREATE VIRTUAL TABLE IF NOT EXISTS spellings USING fts5vocab(spelled, 'row');
                CREATE TABLE IF NOT EXISTS tags(note INTEGER NOT NULL, tag TEXT NOT NULL, lowered TEXT NOT NULL);
                CREATE INDEX IF NOT EXISTS tags_lowered ON tags(lowered);
                CREATE INDEX IF NOT EXISTS tags_note ON tags(note);
                CREATE TABLE IF NOT EXISTS links(note INTEGER NOT NULL, name TEXT NOT NULL, kind TEXT NOT NULL, property TEXT);
                CREATE INDEX IF NOT EXISTS links_name ON links(name);
                CREATE INDEX IF NOT EXISTS links_note ON links(note);
                CREATE TABLE IF NOT EXISTS property_names(note INTEGER NOT NULL, name TEXT NOT NULL, lowered TEXT NOT NULL, list INTEGER NOT NULL);
                CREATE INDEX IF NOT EXISTS property_names_lowered ON property_names(lowered);
                CREATE INDEX IF NOT EXISTS property_names_note ON property_names(note);
                CREATE TABLE IF NOT EXISTS property_values(note INTEGER NOT NULL, name TEXT NOT NULL, value TEXT NOT NULL, number REAL, date REAL, link TEXT, derived INTEGER NOT NULL DEFAULT 0);
                CREATE INDEX IF NOT EXISTS property_values_name ON property_values(name, value COLLATE NOCASE);
                CREATE INDEX IF NOT EXISTS property_values_note ON property_values(note, name);
                CREATE INDEX IF NOT EXISTS property_values_date ON property_values(name, date) WHERE date IS NOT NULL;
                CREATE INDEX IF NOT EXISTS property_values_number ON property_values(name, number) WHERE number IS NOT NULL;
                CREATE INDEX IF NOT EXISTS property_values_link ON property_values(link) WHERE link IS NOT NULL;
                """)
            if version == "8" || version == "9" {
                // (One known by its title only, with no date, is read once it can be.)
                for row in try db.query("SELECT row, id FROM notes WHERE modified != 0 AND row NOT IN (SELECT note FROM property_values WHERE name = 'date')") {
                    try Self.addDay(toNote: row[0] as! Int, id: row[1] as! String, in: db)
                }
            }
            if let version, ["8", "9", "10"].contains(version) {
                // Read again, as no size matches, if it may have a tag that wasn't one before.
                try db.execute("UPDATE notes SET size = -1 WHERE body LIKE '%(#%'")
            }
            try db.query("INSERT OR REPLACE INTO meta(key, value) VALUES ('version', ?)", [Self.schemaVersion])
        }
        titles = try Self.loadTitles(db)
    }

    private static func loadTitles(_ db: Database) throws -> [TitleEntry] {
        try db.query("SELECT row, id, title FROM notes").map { row in
            let title = row[2] as! String
            return TitleEntry(row: row[0] as! Int, id: row[1] as! String, title: title, matching: Fuzzy.Title(title))
        }
    }

    // MARK: Keeping up to date

    /// Brings the index in line with the vault: indexes new and changed notes, forgets
    /// deleted ones. Returns how many notes were (re)indexed. A note that can't be read
    /// keeps what was indexed for it before (a new one is indexed by title only), with its
    /// old date, so the next update tries again: indexed as empty with its new date, it
    /// dropped out of search until it next changed.
    @discardableResult
    public func update(notes: [Note]) throws -> Int {
        var stored: [Note.ID: (row: Int, modified: Double, size: Int, title: String)] = [:]
        for row in try db.query("SELECT id, row, modified, size, title FROM notes") {
            stored[row[0] as! String] = (row[1] as! Int, row[2] as! Double, row[3] as! Int, row[4] as! String)
        }
        let current = Set(notes.map(\.id))
        let removed = stored.filter { !current.contains($0.key) }.map(\.value.row)
        // A note iCloud has taken off the device keeps what was indexed for it (its kind, when
        // it was read, its text): emptied to its title, home lost its clips and kinds until each
        // came back. Indexed again once it's back, if it changed meanwhile. One never indexed is
        // indexed by title only, with no date, so it's indexed fully once downloaded.
        let changed = notes.filter { note in
            guard let known = stored[note.id] else { return true }
            guard note.isDownloaded else { return false }
            // (By size too: a script can change a file and put its date back.)
            if known.modified != note.modified.timeIntervalSince1970 || note.size.map({ $0 != known.size }) == true { return true }
            // Or its title alone is known differently now (unless that's because iCloud has taken
            // its text, and only its file's name can be seen).
            return known.title != note.title && NoteReader.isOnDevice(note.url)
        }

        if !removed.isEmpty {
            try db.transaction {
                for row in removed { try delete(row: row) }
            }
        }
        var unreadable: [Note.ID] = []
        var indexed = 0
        for batch in stride(from: 0, to: changed.count, by: 200).map({ Array(changed[$0..<min($0 + 200, changed.count)]) }) {
            let prepared = batch.map { note in (note, note.isDownloaded ? try? NoteReader.read(contentsOf: note.url) : nil) }
            try db.transaction {
                for (note, text) in prepared {
                    if note.isDownloaded, text == nil {
                        unreadable.append(note.id)
                        if stored[note.id] != nil { continue } // Kept as last indexed.
                    } else {
                        indexed += 1
                    }
                    if let existing = stored[note.id] { try delete(row: existing.row) }
                    try insert(note, text: text)
                }
            }
        }
        unreadableNotes = unreadable
        if !removed.isEmpty || !changed.isEmpty { titles = try Self.loadTitles(db) }
        return indexed
    }

    /// The full-text tables, which all read their text from `notes` (stored once).
    private static let textTables = ["words", "grams", "spelled"]

    private func delete(row: Int) throws {
        // External-content tables are told what text to forget before the row goes.
        if let old = try db.query("SELECT title, body, properties FROM notes WHERE row = ?", [row]).first {
            for table in Self.textTables {
                try db.query("INSERT INTO \(table)(\(table), rowid, title, body, properties) VALUES ('delete', ?, ?, ?, ?)", [row, old[0], old[1], old[2]])
            }
        }
        for table in ["notes WHERE row", "tags WHERE note", "links WHERE note", "property_names WHERE note", "property_values WHERE note"] {
            try db.query("DELETE FROM \(table) = ?", [row])
        }
    }

    private func insert(_ note: Note, text: String?) throws {
        // Indexed by title only (not downloaded, or unreadable): no date, so it's indexed fully
        // once it can be read.
        let modified = text == nil ? 0 : note.modified.timeIntervalSince1970
        // Properties are searchable but kept apart from the text, so snippets read naturally.
        let body = text.map { PlainText.strippingMarkers(from: $0, includingFrontmatter: false) } ?? ""
        let frontmatter = text.flatMap(Frontmatter.parse)
        let properties = frontmatter?.body ?? ""
        let folder = (note.id as NSString).deletingLastPathComponent
        try db.query("INSERT INTO notes(id, title, modified, body, properties, folder, created, edited, size) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                     [note.id, note.title, modified, body, properties, folder, note.created.timeIntervalSince1970, note.modified.timeIntervalSince1970,
                      text == nil ? -1 : note.size ?? -1])
        let row = db.lastInsertedRow
        for table in Self.textTables {
            try db.query("INSERT INTO \(table)(rowid, title, body, properties) VALUES (?, ?, ?, ?)", [row, note.title, body, properties])
        }
        guard let text else { return }
        for tag in NoteTags.tags(in: text) {
            try db.query("INSERT INTO tags(note, tag, lowered) VALUES (?, ?, ?)", [row, tag, tag.lowercased()])
        }
        var seenLinks = Set<String>()
        for link in Self.links(in: text, frontmatter: frontmatter) where seenLinks.insert("\(link.name)\n\(link.kind.rawValue)\n\(link.property ?? "")").inserted {
            try db.query("INSERT INTO links(note, name, kind, property) VALUES (?, ?, ?, ?)", [row, link.name, link.kind.rawValue, link.property])
        }
        var names = Set<String>()
        for property in frontmatter?.properties ?? [] where names.insert(property.key.lowercased()).inserted {
            try db.query("INSERT INTO property_names(note, name, lowered, list) VALUES (?, ?, ?, ?)",
                         [row, property.key, property.key.lowercased(), property.isList ? 1 : 0])
        }
        // Each value once per note and name, typed where it reads as a number or a date, and
        // with the name it links to if it's a link, so queries compare them as they are.
        var values = Set<String>()
        for property in frontmatter?.properties ?? [] {
            let name = property.key.lowercased()
            for value in property.values.map({ $0.trimmingCharacters(in: .whitespaces) }) where !value.isEmpty {
                guard values.insert(name + "\n" + value).inserted else { continue }
                try db.query("INSERT INTO property_values(note, name, value, number, date, link) VALUES (?, ?, ?, ?, ?, ?)",
                             [row, name, value, PropertyValueKinds.number(value), PropertyValueKinds.date(value), LinkName.onlyLink(in: value)])
            }
        }
        if !values.contains(where: { $0.hasPrefix("date\n") }) { try Self.addDay(toNote: row, id: note.id, in: db) }
    }

    /// For a note that gives no `date`, the day its file name starts with, if it does: worked
    /// out here (`derived`), and never written in the note. It's found, sorted and shown by
    /// that day as if it gave it, but still counts as having no `date`, and the day isn't
    /// among the values notes give.
    private static func addDay(toNote row: Int, id: Note.ID, in db: Database) throws {
        guard let day = Recall.day((id as NSString).lastPathComponent), let date = PropertyValueKinds.date(day) else { return }
        try db.query("INSERT INTO property_values(note, name, value, date, derived) VALUES (?, 'date', ?, ?, 1)", [row, day, date])
    }

    /// How a note links to another.
    public enum LinkKind: String, Sendable, CaseIterable {
        /// `[[Note]]` or `[text](Note.md)` in the text.
        case text
        /// `![[Note]]` or `![[image.png]]`.
        case embed
        /// A link in a property (`people: "[[Ann]]"`).
        case property
    }

    /// Each link in a note, by the name it links to (lowercased, as `linkedNames`), with its kind
    /// and, for one in a property, the property's name.
    static func links(in text: String, frontmatter: Frontmatter?) -> [(name: String, kind: LinkKind, property: String?)] {
        var links: [(name: String, kind: LinkKind, property: String?)] = []
        for token in MarkdownParser.parse(text) {
            switch token.kind {
            case .wikiLink(let target): links.append((LinkName.normalised(target), .text, nil))
            case .embed(let target): links.append((LinkName.normalised(target), .embed, nil))
            case .image(let destination):
                let decoded = destination.removingPercentEncoding ?? destination
                if !decoded.contains("://") { links.append((LinkName.normalised(decoded), .embed, nil)) }
            case .link(let destination):
                let decoded = destination.removingPercentEncoding ?? destination
                if !decoded.contains("://"), decoded.lowercased().contains(".md") { links.append((LinkName.normalised(decoded), .text, nil)) }
            default: continue
            }
        }
        if let frontmatter {
            let ns = text as NSString
            for property in frontmatter.properties {
                for match in propertyLink.matches(in: text, range: property.range) {
                    links.append((LinkName.normalised(ns.substring(with: match.range(at: 1))), .property, property.key.lowercased()))
                }
            }
        }
        return links
    }

    private static let propertyLink = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n|]+)"#)

    /// The lowercased note names a text links to, for finding backlinks quickly.
    static func linkedNames(in text: String) -> [String] {
        func name(_ target: String) -> String {
            var name = target.split(separator: "#", omittingEmptySubsequences: false).first.map(String.init) ?? target
            name = (name as NSString).lastPathComponent
            if name.lowercased().hasSuffix(".md") { name = String(name.dropLast(3)) }
            return name.lowercased()
        }
        // Wikilinks and embeds, those in the frontmatter too (`people: "[[Ann]]"`), then
        // Markdown links to notes.
        return LinkUpdater.wikiLinks(in: text).map { name($0.target) } + MarkdownParser.parse(text).compactMap { token in
            switch token.kind {
            case .link(let destination):
                let decoded = destination.removingPercentEncoding ?? destination
                return decoded.contains("://") || !decoded.lowercased().contains(".md") ? nil : name(decoded)
            default:
                return nil
            }
        }
    }

    // MARK: Searching

    /// Searches titles and text. Words may be partial or misspelled and come in any order;
    /// `#tag` words filter by tag (including nested tags such as `#work/imprint`).
    public func search(_ query: String, limit: Int = 50) throws -> [SearchResult] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let tags = terms.filter { $0.hasPrefix("#") && $0.count > 1 }.map { String($0.dropFirst()).lowercased() }
        let words = terms.filter { !$0.hasPrefix("#") }.flatMap(Fuzzy.words)
        let allowed = try tags.isEmpty ? nil : notes(taggedWithAll: tags)

        guard !words.isEmpty else {
            guard let allowed else { return [] }
            return try db.query("SELECT id, title, row FROM notes ORDER BY modified DESC").compactMap { row in
                allowed.contains(row[2] as! Int) ? SearchResult(id: row[0] as! String, title: row[1] as! String, snippet: nil, matchedTitle: false) : nil
            }.prefix(limit).map { $0 }
        }

        // Titles first, best match first.
        // (In steps, with types: as one expression, the iOS build couldn't type-check it.)
        let candidates = titles.filter { allowed?.contains($0.row) ?? true }
        let scored: [(entry: TitleEntry, score: Int)] = candidates.compactMap { entry in
            Fuzzy.titleScore(words: words, title: entry.matching).map { (entry, $0) }
        }
        let titleMatches = scored.sorted { $0.score != $1.score ? $0.score < $1.score : $0.entry.title.count < $1.entry.title.count }
            .map { ($0.entry, $0.score) }

        // Then text, by relevance: whole words and word forms, then parts of words.
        // Tags filter inside the query, so the best 200 are the best 200 with those tags.
        let whole = try wordQuery(words)
        var bodyMatches = try matches(in: "words", query: whole, taggedWithAll: tags)
        let wholeRows = Set(bodyMatches.map(\.row))
        var partialRows = Set<Int>(), partial = ""
        if bodyMatches.count < limit, words.allSatisfy({ $0.count >= 3 }) {
            partial = words.map { "\"\($0)\"" }.joined(separator: " AND ")
            let more = try matches(in: "grams", query: partial, taggedWithAll: tags).filter { !wholeRows.contains($0.row) }
            partialRows = Set(more.map(\.row))
            bodyMatches += more
        }

        var seen = Set<Int>()
        var found: [(row: Int, id: Note.ID, title: String, matchedTitle: Bool)] = []
        for (entry, _) in titleMatches where found.count < limit && seen.insert(entry.row).inserted {
            found.append((entry.row, entry.id, entry.title, true))
        }
        for match in bodyMatches where found.count < limit && (allowed?.contains(match.row) ?? true) && seen.insert(match.row).inserted {
            found.append((match.row, match.id, match.title, false))
        }
        // A piece of the text, only for the notes given back: cutting one for each of the 200
        // matches took longer than finding them.
        let rows = found.map(\.row)
        let snippets = try self.snippets(in: "words", query: whole, rows: rows.filter(wholeRows.contains))
            .merging(self.snippets(in: "grams", query: partial, rows: rows.filter(partialRows.contains))) { a, _ in a }
        return found.map { SearchResult(id: $0.id, title: $0.title, snippet: snippets[$0.row], matchedTitle: $0.matchedTitle) }
    }

    /// An FTS5 query for every word, each the start of a word; those in quotes together, in
    /// order. Nil without any.
    static func match(for text: String) -> String? {
        let terms = FilterText.tokens(text).flatMap { token -> [String] in
            let words = Fuzzy.words(token)
            return token.contains("\"") && !words.isEmpty ? [words.joined(separator: " ")] : words
        }
        return terms.isEmpty ? nil : terms.map { "\"\($0)\"*" }.joined(separator: " AND ")
    }

    /// Where a note's text has these words (as `NoteQuery.Filter.text` finds them): a few words
    /// each side, with each match between `SearchResult.matchStart` and its end. Nil when
    /// they're only in its title or properties.
    public func snippet(of text: String, in id: Note.ID) throws -> String? {
        guard let match = Self.match(for: text) else { return nil }
        let rows = try db.query("""
            SELECT snippet(words, 1, char(2), char(3), '…', 14) FROM words
            WHERE words MATCH ? AND rowid = (SELECT row FROM notes WHERE id = ?)
            """, [match, id])
        guard let found = rows.first?[0] as? String, found.contains(SearchResult.matchStart) else { return nil }
        return found.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// An FTS5 query in which each word may be a prefix or a near-miss of a word in the vault.
    private func wordQuery(_ words: [String]) throws -> String {
        try words.map { word in
            let variants = [word] + (try corrections(for: word))
            return "(" + variants.map { "\"\($0)\"*" }.joined(separator: " OR ") + ")"
        }.joined(separator: " AND ")
    }

    /// Words in the vault one or two typos away from `word`, if nothing starts with it.
    /// Looked up in words as written (`spellings`), not word stems, so "meetng" finds "meeting".
    private func corrections(for word: String) throws -> [String] {
        let typos = Fuzzy.allowedTypos(for: word)
        guard typos > 0, let first = word.first else { return [] }
        let exists = try db.query("SELECT 1 FROM spellings WHERE term >= ? AND term < ? LIMIT 1", [word, word + "\u{10FFFF}"])
        guard exists.isEmpty else { return [] }
        let candidates = try db.query(
            "SELECT term, doc FROM spellings WHERE term >= ? AND term < ? AND length(term) BETWEEN ? AND ?",
            [String(first), String(first) + "\u{10FFFF}", word.count - typos, word.count + typos]
        )
        return candidates
            .compactMap { row -> (String, Int, Int)? in
                let term = row[0] as! String
                return Fuzzy.editDistance(word, term, limit: typos).map { (term, $0, row[1] as! Int) }
            }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.2 > $1.2 }
            .prefix(3)
            .map(\.0)
    }

    private struct BodyMatch { let row: Int; let id: Note.ID; let title: String }

    private func matches(in table: String, query: String, taggedWithAll tags: [String] = []) throws -> [BodyMatch] {
        let tagged = tags.map { _ in " AND \(table).rowid IN (SELECT note FROM tags WHERE lowered = ? OR lowered LIKE ? ESCAPE '\\')" }.joined()
        let sql = """
            SELECT n.row, n.id, n.title
            FROM \(table) JOIN notes n ON n.row = \(table).rowid
            WHERE \(table) MATCH ?\(tagged) ORDER BY bm25(\(table), 8.0, 1.0, 0.5) LIMIT 200
            """
        var parameters = [query]
        for tag in tags { parameters += [tag, Self.likePattern(under: tag)] }
        return try db.query(sql, parameters).map {
            BodyMatch(row: $0[0] as! Int, id: $0[1] as! String, title: $0[2] as! String)
        }
    }

    /// The matching piece of each of these notes' text, by row. (`+rowid`, so the words are
    /// looked up once: without it, SQLite looks them up again for each note, which for the
    /// start of a word, as "d" or "design me", took as long as cutting every piece.)
    private func snippets(in table: String, query: String, rows: [Int]) throws -> [Int: String] {
        guard !rows.isEmpty else { return [:] }
        let found = try db.query("""
            SELECT rowid, snippet(\(table), 1, char(2), char(3), '…', 12) FROM \(table)
            WHERE \(table) MATCH ? AND +rowid IN (\(rows.map(String.init).joined(separator: ",")))
            """, [query])
        return Dictionary(found.map { ($0[0] as! Int, $0[1] as? String ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    private func notes(taggedWithAll tags: [String]) throws -> Set<Int> {
        var result: Set<Int>?
        for tag in tags {
            let rows = try db.query("SELECT note FROM tags WHERE lowered = ? OR lowered LIKE ? ESCAPE '\\'", [tag, Self.likePattern(under: tag)])
            let notes = Set(rows.map { $0[0] as! Int })
            result = result.map { $0.intersection(notes) } ?? notes
        }
        return result ?? []
    }

    /// A LIKE pattern for the tags nested under `tag` (`work/…` under `work`).
    static func likePattern(under tag: String) -> String {
        escapedLike(tag) + "/%"
    }

    /// Text for a LIKE pattern, with its own `%` and `_` (and the escape) taken literally.
    static func escapedLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
    }

    /// Every tag in the vault with how many notes use it, most used first.
    public func allTags() throws -> [(tag: String, count: Int)] {
        try db.query("SELECT MIN(tag), COUNT(DISTINCT note) FROM tags GROUP BY lowered ORDER BY COUNT(DISTINCT note) DESC, lowered")
            .map { ($0[0] as! String, $0[1] as! Int) }
    }

    /// Every note's tags, as written, for notes that have any.
    public func tagsByNote() throws -> [Note.ID: [String]] {
        var result: [Note.ID: [String]] = [:]
        for row in try db.query("SELECT n.id, t.tag FROM tags t JOIN notes n ON n.row = t.note") {
            result[row[0] as! String, default: []].append(row[1] as! String)
        }
        return result
    }

    /// Every value given to each property (by its name, lowercased), with how many notes give
    /// it, most used first: to suggest in that field again. Short values only: a long one is
    /// prose, not something to pick again.
    public func propertyValues() throws -> [String: [(value: String, count: Int)]] {
        var result: [String: [(value: String, count: Int)]] = [:]
        for row in try db.query("SELECT name, value, COUNT(DISTINCT note) FROM property_values WHERE length(value) <= 80 AND NOT derived GROUP BY name, value ORDER BY COUNT(DISTINCT note) DESC, value") {
            result[row[0] as! String, default: []].append((row[1] as! String, row[2] as! Int))
        }
        return result
    }

    /// Every property name in the vault with how many notes use it, most used first. Names
    /// differing only in case are one, as they are to Obsidian, spelled as most notes spell it.
    public func propertyNames() throws -> [(name: String, count: Int)] {
        var names: [(name: String, count: Int)] = []
        var positions: [String: Int] = [:]
        for row in try db.query("SELECT name, COUNT(*) FROM property_names GROUP BY name ORDER BY COUNT(*) DESC, name") {
            let name = row[0] as! String, count = row[1] as! Int
            if let position = positions[name.lowercased()] {
                names[position].count += count
            } else {
                positions[name.lowercased()] = names.count
                names.append((name, count))
            }
        }
        return names.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    // MARK: Queries

    /// The notes a query finds, in its order.
    public func notes(matching query: NoteQuery, now: Date = Date()) throws -> [Note.ID] {
        let (sql, bindings) = query.sql(now: now)
        return try db.query(sql, bindings).map { $0[0] as! String }
    }

    /// Some properties' values for some notes, as a list's columns show them: by note, then by
    /// property name (in lowercase), each value as written, in order.
    public func propertyValues(_ names: [String], of ids: [Note.ID]) throws -> [Note.ID: [String: [String]]] {
        let names = Array(Set(names.map { $0.lowercased() }))
        guard !names.isEmpty, !ids.isEmpty else { return [:] }
        var result: [Note.ID: [String: [String]]] = [:]
        // In batches, within SQLite's limit on bindings.
        for start in stride(from: 0, to: ids.count, by: 400) {
            let batch = Array(ids[start..<min(start + 400, ids.count)])
            let sql = "SELECT n.id, v.name, v.value FROM property_values v JOIN notes n ON n.row = v.note "
                + "WHERE v.name IN (\(names.map { _ in "?" }.joined(separator: ","))) AND n.id IN (\(batch.map { _ in "?" }.joined(separator: ","))) "
                + "ORDER BY v.rowid"
            for row in try db.query(sql, names + batch) {
                guard let id = row[0] as? String, let name = row[1] as? String, let value = row[2] as? String else { continue }
                result[id, default: [:]][name, default: []].append(value)
            }
        }
        return result
    }

    /// Some properties' values for every note that gives any: by note, then by property name
    /// in lowercase. For how notes look in note lists.
    public func propertyValues(named names: [String]) throws -> [Note.ID: [String: [String]]] {
        let names = Array(Set(names.map { $0.lowercased() }))
        guard !names.isEmpty else { return [:] }
        var result: [Note.ID: [String: [String]]] = [:]
        let sql = "SELECT n.id, v.name, v.value FROM property_values v JOIN notes n ON n.row = v.note "
            + "WHERE v.name IN (\(names.map { _ in "?" }.joined(separator: ","))) ORDER BY v.rowid"
        for row in try db.query(sql, names) {
            guard let id = row[0] as? String, let name = row[1] as? String, let value = row[2] as? String else { continue }
            result[id, default: [:]][name, default: []].append(value)
        }
        return result
    }

    /// The properties the notes a query finds use, with how many of them use each, most used
    /// first: what's worth sorting such a list by, or showing as its columns. Names differing
    /// only in case are one, spelled as most of the notes spell it.
    public func propertyNames(matching query: NoteQuery, now: Date = Date()) throws -> [(name: String, count: Int)] {
        var finding = query
        finding.sort = []
        finding.limit = nil
        let (sql, bindings) = finding.sql(now: now)
        var names: [(name: String, count: Int)] = []
        var positions: [String: Int] = [:]
        let counting = "SELECT p.name, COUNT(*) FROM property_names p JOIN notes m ON m.row = p.note "
            + "WHERE m.id IN (\(sql)) GROUP BY p.name ORDER BY COUNT(*) DESC, p.name"
        for row in try db.query(counting, bindings) {
            let name = row[0] as! String, count = row[1] as! Int
            if let position = positions[name.lowercased()] {
                names[position].count += count
            } else {
                positions[name.lowercased()] = names.count
                names.append((name, count))
            }
        }
        return names.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    /// How many notes a query finds.
    public func count(matching query: NoteQuery, now: Date = Date()) throws -> Int {
        var counting = query
        counting.sort = []
        counting.limit = nil
        let (sql, bindings) = counting.sql(now: now)
        return try db.query("SELECT COUNT(*) FROM (\(sql))", bindings).first?.first as? Int ?? 0
    }

    /// A property as the vault uses it: for the properties view.
    public struct PropertySummary: Sendable, Equatable, Identifiable {
        /// As most notes spell it.
        public var name: String
        /// Spellings differing only in case, other than `name`, as notes write them.
        public var otherSpellings: [String]
        public var noteCount: Int
        /// Notes writing it as a list, of `noteCount`.
        public var listCount: Int
        /// Of its values, how many read as numbers and as dates, and how many there are in all,
        /// to tell its type, or notice values that don't fit it.
        public var numberValues: Int
        public var dateValues: Int
        public var linkValues: Int
        public var valueCount: Int
        /// Different values.
        public var distinctValues: Int
        public var id: String { name.lowercased() }
    }

    /// Every property in the vault, most used first.
    public func propertySummaries() throws -> [PropertySummary] {
        var summaries: [String: PropertySummary] = [:]
        var spellings: [String: [(String, Int)]] = [:]
        for row in try db.query("SELECT lowered, name, COUNT(*), SUM(list) FROM property_names GROUP BY lowered, name") {
            let lowered = row[0] as! String, name = row[1] as! String, count = row[2] as! Int, lists = row[3] as? Int ?? 0
            spellings[lowered, default: []].append((name, count))
            var summary = summaries[lowered] ?? PropertySummary(name: name, otherSpellings: [], noteCount: 0, listCount: 0, numberValues: 0,
                                                                dateValues: 0, linkValues: 0, valueCount: 0, distinctValues: 0)
            summary.noteCount += count
            summary.listCount += lists
            summaries[lowered] = summary
        }
        for (lowered, names) in spellings {
            let sorted = names.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
            summaries[lowered]?.name = sorted[0]
            summaries[lowered]?.otherSpellings = Array(sorted.dropFirst())
        }
        for row in try db.query("SELECT name, COUNT(*), COUNT(number), COUNT(date), COUNT(link), COUNT(DISTINCT value COLLATE NOCASE) FROM property_values WHERE NOT derived GROUP BY name") {
            let lowered = row[0] as! String
            summaries[lowered]?.valueCount = row[1] as! Int
            summaries[lowered]?.numberValues = row[2] as! Int
            summaries[lowered]?.dateValues = row[3] as! Int
            summaries[lowered]?.linkValues = row[4] as! Int
            summaries[lowered]?.distinctValues = row[5] as! Int
        }
        return summaries.values.sorted { $0.noteCount != $1.noteCount ? $0.noteCount > $1.noteCount : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A property's values, each with how many notes give it, most used first. Values differing
    /// only in case are one, spelled as most notes spell it.
    public func values(ofProperty name: String) throws -> [(value: String, count: Int)] {
        var merged: [String: (value: String, count: Int, best: Int)] = [:]
        for row in try db.query("SELECT value, COUNT(DISTINCT note) FROM property_values WHERE name = ? AND NOT derived GROUP BY value", [name.lowercased()]) {
            let value = row[0] as! String, count = row[1] as! Int
            let key = value.lowercased()
            if var existing = merged[key] {
                if count > existing.best { existing.value = value; existing.best = count }
                existing.count += count
                merged[key] = existing
            } else {
                merged[key] = (value, count, count)
            }
        }
        return merged.values.map { ($0.value, $0.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.value.localizedStandardCompare($1.value) == .orderedAscending }
    }

    /// Each note's first value of some properties (by name, lowercased), for every note that
    /// has any: what a list of notes shows under each title (its type, its format, when it was read).
    public func firstValues(of names: [String]) throws -> [Note.ID: [String: String]] {
        let names = Array(Set(names.map { $0.lowercased() }))
        guard !names.isEmpty else { return [:] }
        var result: [Note.ID: [String: String]] = [:]
        let sql = "SELECT n.id, v.name, v.value FROM property_values v JOIN notes n ON n.row = v.note "
            + "WHERE v.name IN (\(names.map { _ in "?" }.joined(separator: ","))) AND v.value != '' ORDER BY v.rowid"
        for row in try db.query(sql, names) {
            guard let id = row[0] as? String, let name = row[1] as? String, let value = row[2] as? String else { continue }
            if result[id]?[name] == nil { result[id, default: [:]][name] = value }
        }
        return result
    }

    /// How many words are in the text of each note whose `property` is `value` (a kind's notes,
    /// say), for how long each takes to read.
    public func wordCounts(whereProperty property: String, is value: String) throws -> [Note.ID: Int] {
        var result: [Note.ID: Int] = [:]
        let sql = "SELECT DISTINCT n.id, n.body FROM property_values v JOIN notes n ON n.row = v.note WHERE v.name = ? AND v.value = ? COLLATE NOCASE"
        for row in try db.query(sql, [property.lowercased(), value]) {
            guard let id = row[0] as? String, let body = row[1] as? String else { continue }
            // Runs of anything but spaces and line breaks, counted in the UTF-8: quick on long
            // articles, and near enough a count of words for minutes to read.
            var words = 0, inWord = false
            for byte in body.utf8 {
                let isSpace = byte == 32 || byte == 10 || byte == 9 || byte == 13
                if !isSpace, !inWord { words += 1 }
                inWord = !isSpace
            }
            result[id] = words
        }
        return result
    }

    /// The notes that are lists: those with `list-from`, `list-tags`, `list-where` or `list-notes`.
    public func listNotes() throws -> [Note.ID] {
        let keys = ListDefinition.Key.defining
        return try db.query("SELECT DISTINCT n.id FROM property_names p JOIN notes n ON n.row = p.note WHERE p.lowered IN (\(keys.map { _ in "?" }.joined(separator: ", ")))",
                            keys).compactMap { $0[0] as? String }
    }

    /// Every name any note links to or embeds, in lowercase: for finding images no note shows.
    public func linkedNames() throws -> Set<String> {
        Set(try db.query("SELECT DISTINCT name FROM links", []).compactMap { $0[0] as? String })
    }

    /// The notes that link to a name, with how (in the text, as an embed, from a property).
    public func linking(to name: String) throws -> [(note: Note.ID, kind: LinkKind, property: String?)] {
        try db.query("SELECT DISTINCT n.id, l.kind, l.property FROM links l JOIN notes n ON n.row = l.note WHERE l.name = ?", [LinkName.normalised(name)])
            .map { ($0[0] as! String, LinkKind(rawValue: $0[1] as! String) ?? .text, $0[2] as? String) }
    }

    // MARK: Links between notes

    /// The notes linking to `note`, each with the line the link is on.
    /// Each also says which properties it links from, what type it is (`typeProperty`) and
    /// when it was. `read` gives a note's text, or nil to leave the note out; one that isn't
    /// downloaded is still listed, as the index knows of its link, without the line it's on.
    public func backlinks(to note: Note, notes: [Note], typeProperty: String = "type",
                          read: @Sendable (Note) -> String? = { try? NoteReader.read(contentsOf: $0.url) }) throws -> [Backlink] {
        var candidates: [Note.ID] = []
        var properties: [Note.ID: [String]] = [:]
        var types: [Note.ID: String] = [:]
        var dates: [Note.ID: Date] = [:]
        let rows = try db.query("""
            SELECT n.id, l.property,
                (SELECT v.value FROM property_values v WHERE v.note = n.row AND lower(v.name) = ? AND v.value != '' LIMIT 1),
                (SELECT v.date FROM property_values v WHERE v.note = n.row AND lower(v.name) IN ('date', 'published', 'saved') AND v.date IS NOT NULL
                 ORDER BY v.derived, CASE lower(v.name) WHEN 'date' THEN 0 WHEN 'published' THEN 1 ELSE 2 END LIMIT 1),
                n.created
            FROM links l JOIN notes n ON n.row = l.note WHERE l.name = ?
            """, [typeProperty.lowercased(), note.name.lowercased()])
        for row in rows {
            let id = row[0] as! String
            if properties[id] == nil { candidates.append(id); properties[id] = [] }
            if let property = row[1] as? String, !property.isEmpty, !properties[id]!.contains(property) { properties[id]!.append(property) }
            if let type = row[2] as? String { types[id] = type }
            if let date = (row[3] as? Double) ?? (row[4] as? Double) { dates[id] = Date(timeIntervalSince1970: date) }
        }
        let resolver = LinkResolver(notes: notes)
        let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return candidates.compactMap { id -> Backlink? in
            guard id != note.id, let source = byID[id] else { return nil }
            guard let text = read(source) else {
                guard !source.isDownloaded, resolver.resolve(wikiTarget: note.name, from: id)?.id == note.id else { return nil }
                return Backlink(noteID: id, title: source.title, context: "", properties: properties[id] ?? [], type: types[id], date: dates[id])
            }
            let ns = text as NSString
            func backlink(at range: NSRange) -> Backlink {
                let line = ns.substring(with: ns.lineRange(for: NSRange(location: range.location, length: 0)))
                return Backlink(noteID: id, title: source.title, context: PlainText.strippingMarkers(from: line).trimmingCharacters(in: .whitespacesAndNewlines),
                                range: range, properties: properties[id] ?? [], type: types[id], date: dates[id])
            }
            // Wikilinks and embeds, in the frontmatter too (most of a note's links can be in
            // its properties: Obsidian counts them, and Point missed them), then Markdown links.
            for link in LinkUpdater.wikiLinks(in: text) where resolver.resolve(wikiTarget: link.target, from: id)?.id == note.id {
                return backlink(at: NSRange(location: link.location, length: (link.target as NSString).length))
            }
            for token in MarkdownParser.parse(text) {
                guard case .link(let destination) = token.kind, resolver.resolve(markdownDestination: destination, from: id)?.id == note.id else { continue }
                return backlink(at: token.range)
            }
            return nil
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Places where other notes mention `note` by name without linking to it: at most
    /// `perNote` from each note and `limit` in all, because a note named after a common word
    /// ("Meeting") can be mentioned thousands of times. `read` is as for `backlinks`.
    public func unlinkedMentions(of note: Note, notes: [Note], perNote: Int = 3, limit: Int = 50,
                                 read: @Sendable (Note) -> String? = { try? NoteReader.read(contentsOf: $0.url) }) throws -> [Mention] {
        let titleWords = Fuzzy.words(note.title)
        guard !titleWords.isEmpty else { return [] }
        let phrase = "\"" + titleWords.joined(separator: " ") + "\""
        let candidates = try db.query("SELECT n.id FROM words JOIN notes n ON n.row = words.rowid WHERE words MATCH ? LIMIT 200",
                                      ["body : " + phrase]).map { $0[0] as! String }
        let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var mentions: [Mention] = []
        for id in candidates where id != note.id {
            guard mentions.count < limit else { break }
            guard let source = byID[id], let text = read(source) else { continue }
            mentions += Self.mentions(of: note.title, in: text, noteID: id, noteTitle: source.title).prefix(perNote)
        }
        return Array(mentions.prefix(limit))
    }

    /// Whole-word, any-case occurrences of `title` in `text` that aren't already part of a
    /// link, code, a tag or frontmatter.
    static func mentions(of title: String, in text: String, noteID: Note.ID, noteTitle: String) -> [Mention] {
        let ns = text as NSString
        let excluded = MarkdownParser.parse(text).filter { token in
            switch token.kind {
            case .wikiLink, .embed, .link, .image, .url, .code, .codeBlock, .frontmatter, .tag: true
            default: false
            }
        }.map(\.range)
        var mentions: [Mention] = []
        var searchRange = NSRange(location: 0, length: ns.length)
        while true {
            let found = ns.range(of: title, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange)
            guard found.location != NSNotFound else { break }
            searchRange = NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found))
            func isWordCharacter(_ index: Int) -> Bool {
                guard index >= 0, index < ns.length, let scalar = Unicode.Scalar(ns.character(at: index)) else { return false }
                return CharacterSet.alphanumerics.contains(scalar)
            }
            guard !isWordCharacter(found.location - 1), !isWordCharacter(NSMaxRange(found)),
                  !excluded.contains(where: { NSIntersectionRange($0, found).length > 0 }) else { continue }
            let line = ns.substring(with: ns.lineRange(for: found))
            mentions.append(Mention(noteID: noteID, title: noteTitle, range: found, matched: ns.substring(with: found),
                                    context: PlainText.strippingMarkers(from: line).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return mentions
    }
}
