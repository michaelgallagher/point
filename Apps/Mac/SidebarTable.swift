import AppKit
import EditorKit
import IndexKit
import SwiftUI
import VaultKit

/// One row of the sidebar: a section label, a divider, a folder or tag, or a note.
enum SidebarRow: Hashable {
    /// A section's label, which folds the section away or opens it again.
    case header(SidebarSection)
    case divider
    /// A folder, tag or other place. `inTree` when it's in a tree that unfolds (Folders, Tags),
    /// rather than a list of places (the top of the sidebar, pins): only there does it unfold.
    case place(SidebarPlace, depth: Int, inTree: Bool = false)
    case note(Note.ID)
    /// A tag in the tree, with those it's nested in, from the top.
    case topic(String, above: [String] = [])
    /// A tag away from its place in the tree: found by its name, or with no place yet.
    case foundTopic(String, also: String? = nil)
    /// Someone the notes name, under People.
    case person(String)
    /// An image in the folder, by its path from the vault's root.
    case image(String)
    /// A note in the trash.
    case trashed(VaultTrash.Item)
    /// A heading over notes by date ("Today", "October", "2025"), with the first note under it
    /// (so two headings with the same name, in an odd order, are still two rows).
    case dateGroup(String, first: Note.ID)
    /// Between two days in a list by day.
    case dayBreak(first: Note.ID)
    /// How much is here ("12 notes"), first in the note list.
    case count(String)
    /// After a folder's recent notes: how many older ones it has, to show them (or, shown,
    /// to hide them again).
    case older(Int, shown: Bool)

    /// What a row opens in a tab, if it's a note's row (its ID), an image's (its path), or a
    /// topic's or person's (their page; see `VaultStore.opened`).
    var noteID: Note.ID? {
        switch self {
        case .note(let id): id
        case .image(let path): path
        case .topic(let name, _), .foundTopic(let name, _): Subject.tag(name).pageID
        case .person(let name): Subject.person(name).pageID
        default: nil
        }
    }

    /// A folder, tag or note (in the trash too), rather than a label, divider or switch.
    var isItem: Bool {
        switch self {
        case .place, .note, .topic, .foundTopic, .person, .image, .trashed: true
        case .header, .divider, .dateGroup, .dayBreak, .count, .older: false
        }
    }
}

/// The sidebar's sections, each of which can be folded away.
enum SidebarSection: Hashable {
    case pinned, folders, tags, types, properties, values, notes, images
    /// Tags that notes have and that aren't in the tree yet.
    case unplacedTopics
    /// Under People, the names that are plainly no one's: organisations, websites.
    case otherNames
    /// The note a property's value links to (a topic's own note), above the notes giving it.
    case linkedNote
    /// A property the sidebar lists, by name, with its values.
    case property(String)

    /// Its label.
    var title: String {
        switch self {
        case .pinned: "Pinned"
        case .folders: "Folders"
        case .tags: "Tags"
        case .types: "Types"
        case .properties: "Properties"
        case .values: "Values"
        case .notes: "Notes"
        case .images: "Images"
        case .linkedNote: "Linked note"
        case .unplacedTopics: "Not placed yet"
        case .otherNames: "Organisations and others"
        case .property(let name): name.prefix(1).uppercased() + name.dropFirst()
        }
    }

    /// How its folding is remembered: by its label (as always), a property's by its name.
    var key: String {
        if case .property(let name) = self { return "property:" + name.lowercased() }
        return title
    }

    static let fixed: [SidebarSection] = [.pinned, .folders, .tags, .types, .properties, .values, .notes, .images, .linkedNote, .unplacedTopics, .otherNames]
}

extension VaultModel {
    /// The rows to show for the current place, in order. A folded section shows only its label.
    /// How an unfolded folder or tag is remembered: a folder by its path, a tag as `#tag`.
    static func expansionKey(_ place: SidebarPlace) -> String {
        switch place {
        case .folder(let path): path
        case .tag(let tag): "#" + tag
        case .tags: "#"
        case .allNotes, .everything, .bookmarks, .trash, .properties, .property, .propertyValue, .types, .kind, .lists, .recent, .saved, .inbox: ""
        }
    }

    /// `expanded` holds the folders and tags unfolded to show the ones inside them. Narrowed by
    /// the filter field: of what would show, only what's named with what's typed (not the tree).
    func sidebarRows(collapsed: Set<SidebarSection>, expanded: Set<String> = [], content: SidebarTable.Content) -> [SidebarRow] {
        // The tree is always the top level, wherever its notes are.
        let place = content == .places ? SidebarPlace.allNotes : place
        let filterText = content == .places ? FilterText("") { _ in false } : filterText
        let filtering = !filterText.isEmpty
        // Folders, tags and images by name, while the filter is plain words; terms are about
        // notes, so with any, only notes show.
        func shows(_ name: String) -> Bool { !filterText.hasTerms && filterText.matchesTitle(name) }
        let matches = filterMatches
        // A note with the words typed in its text or properties too, not only its title.
        let named = titleMatches, worded = wordMatches, hasWords = !filterText.words.isEmpty
        // Only the unread, if asked here or typed (`is:unread`), and the note open from the
        // list while it's open: marking it read doesn't whisk it away.
        let unread: Bool? = filterText.unread ?? (content == .notes && showsOnlyUnread ? true : nil)
        // Read once, not for each note: each is a published property, slow to read thousands
        // of times.
        let selected = selection, looks = store.listLooks
        func shows(_ note: Note) -> Bool {
            guard !hasWords || named.contains(note.id) || worded.contains(note.id) else { return false }
            if let matches, !matches.contains(note.id) { return false }
            guard let unread, note.id != selected else { return true }
            return FilterText.isShown(looks[note.id], unread: unread)
        }
        if content != .places, place == .trash { return trashedNotes.filter { shows($0.title) }.map { .trashed($0) } }
        let images = content == .places ? [] : store.images(in: place).filter { shows($0.name) }
        // The notes column has only notes, except under Types and Properties:
        // the left column has no kinds, properties or values to show, so they're listed here,
        // above the notes.
        if content != .places, place == .tags, store.arrangesTags { return topicRows(collapsed: collapsed, expanded: expanded, named: shows) }
        if content != .places, place == store.peoplePlace {
            return personRows(notes: listedNotes.filter { shows($0) }, named: shows, collapsed: collapsed) + images.map { .image($0.path) }
        }
        guard content != .notes || place.isProperty || place == .types else { return placeNoteRows(listedNotes.filter { shows($0) }) + images.map { .image($0.path) } }
        // Filtering, folded sections open, so what matches in them shows.
        let collapsed = filtering ? [] : collapsed
        var sections: [[SidebarRow]] = []
        var flat = false
        func section(_ name: SidebarSection, _ rows: [SidebarRow]) -> [SidebarRow] {
            // A section with nothing left that matches goes, label and all.
            if filtering, rows.isEmpty { return [] }
            return [.header(name)] + (collapsed.contains(name) ? [] : rows)
        }
        func places(_ rows: [SidebarRow]) -> [SidebarRow] {
            rows.filter { row in
                guard case .place(let place, _, _) = row else { return true }
                return shows(self.title(for: place))
            }
        }
        // Folders, each followed by its subfolders if it's unfolded.
        func folderRows(_ places: [SidebarPlace], depth: Int) -> [SidebarRow] {
            places.flatMap { place -> [SidebarRow] in
                guard case .folder = place, expanded.contains(Self.expansionKey(place)) else { return [.place(place, depth: depth, inTree: true)] }
                return [.place(place, depth: depth, inTree: true)] + folderRows(self.subplaces(of: place), depth: depth + 1)
            }
        }
        let subplaces = subplaces(of: place)
        // Tags, nested ones beneath a tag that's unfolded, as subfolders are.
        func tagRows(depth: Int = 0) -> [SidebarRow] {
            sortedTagEntries.filter { entry in
                let parts = entry.tag.split(separator: "/")
                return (1..<max(parts.count, 1)).allSatisfy { expanded.contains(Self.expansionKey(.tag(parts.prefix($0).joined(separator: "/")))) }
            }.map { .place(.tag($0.tag), depth: depth + $0.depth, inTree: true) }
        }
        let showsTags = store.showsTagsInSidebar && (store.arrangesTags || !tagTree.entries.isEmpty)
        if place == .allNotes {
            // One list, with no headings or dividers: Inbox, every note, Recent and whatever
            // else is chosen in Settings; the filters saved at the top, and pins; Tags and the
            // folders, which unfold; and the trash.
            flat = true
            var top: [SidebarPlace] = [.inbox]
            if store.showsAllNotesInSidebar { top.append(.everything) }
            if store.showsRecentInSidebar { top.append(.recent) }
            if store.showsBookmarksInSidebar { top.append(.bookmarks) }
            top += store.shownSidebarKinds.map { .kind(store.kinds.property, $0.name) }
            if store.showsListsInSidebar, !store.listNoteIDs.isEmpty { top.append(.lists) }
            top += store.savedFilters(under: nil) + pins
            // The templates and attachments folders, as places of their own (not in the tree).
            top += store.shownSpecialFolders.map { .folder($0.path) }
            var rows = places(top.map { .place($0, depth: 0) })
            if showsTags {
                // (Arranged, they're listed beside it, as notes are.)
                let isOpen = !store.arrangesTags && expanded.contains(Self.expansionKey(.tags))
                rows += places([.place(.tags, depth: 0, inTree: !store.arrangesTags)] + (isOpen ? tagRows(depth: 1) : []))
            }
            // The folders themselves, without the vault's own row: Inbox is what's in none.
            if store.showsFoldersInSidebar { rows += places(folderRows(subplaces, depth: 0)) }
            sections.append(arrangedAtTop(rows) + places([.place(.trash, depth: 0)]))
        } else if !subplaces.isEmpty {
            // Properties, a property's values and types: labelled.
            let label: SidebarSection = switch place {
            case .property(let name): .property(name)
            case .types: .types
            default: .properties
            }
            sections.append(section(label, places(subplaces.map { .place($0, depth: 0) })))
        }
        // A value that links to a note (a topic, say): that note, to open it, above those
        // giving the value.
        if case .propertyValue(_, let value) = place, let linked = store.linkedNote(ofValue: value), shows(linked.title) {
            sections.append(section(.linkedNote, [.note(linked.id)]))
        }
        // The notes, always under their label, which holds the sort menu.
        let notes = content == .places ? [] : listedNotes.filter { shows($0) }
        if !notes.isEmpty {
            sections.append(section(.notes, placeNoteRows(notes)))
        }
        // A folder's images, after its notes.
        if !images.isEmpty {
            sections.append(section(.images, images.map { .image($0.path) }))
        }
        // Thin dividers between sections (but for the one list at the top).
        if flat, !filtering { return sections.flatMap { $0 } }
        return sections.filter { !$0.isEmpty }.enumerated().flatMap { index, rows in index == 0 ? rows : [.divider] + rows }
    }

    /// How an unfolded topic is remembered: by its way down the tree.
    static func expansionKey(topic: String, above: [String]) -> String {
        Subject.tagPrefix + (above + [topic]).joined(separator: "\u{1F}").lowercased()
    }

    /// The vault's tags as they're arranged, unfolding; then those with no place yet, folded
    /// away. Filtered, those named with what's typed, or that go by it, wherever they are.
    private func topicRows(collapsed: Set<SidebarSection>, expanded: Set<String>, named: (String) -> Bool) -> [SidebarRow] {
        let tree = store.topicTree, unplaced = store.unplacedTopics
        if isFiltering {
            guard !filterText.words.isEmpty, !filterText.hasTerms else { return [] }
            // (Typed as said or as written: "service design" or "service-design".)
            let typed = filterText.words, written = TopicTree.cleaned(typed).lowercased()
            func rank(_ name: String) -> Int? {
                let low = name.lowercased()
                if low == written { return 0 }
                if !written.isEmpty, low.hasPrefix(written) { return 1 }
                if !written.isEmpty, low.contains("-" + written) || low.contains("/" + written) { return 2 }
                if (!written.isEmpty && low.contains(written)) || named(name) { return 3 }
                return tree.aliases(of: name).contains { $0.localizedStandardContains(typed) } ? 3 : nil
            }
            var found: [(name: String, rank: Int)] = []
            for name in tree.names + unplaced { if let rank = rank(name) { found.append((name, rank)) } }
            // Its other name, when that's what was typed and its own doesn't say so.
            func alias(_ name: String) -> String? {
                guard !named(name), written.isEmpty || !name.lowercased().contains(written) else { return nil }
                return tree.aliases(of: name).first { $0.localizedStandardContains(typed) }
            }
            found.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return found.map { SidebarRow.foundTopic($0.name, also: alias($0.name)) }
        }
        func rows(_ names: [String], above: [String]) -> [SidebarRow] {
            names.filter { !above.contains($0) }.flatMap { name -> [SidebarRow] in
                let isOpen = expanded.contains(Self.expansionKey(topic: name, above: above))
                return [.topic(name, above: above)] + (isOpen ? rows(tree.children(of: name), above: above + [name]) : [])
            }
        }
        var result = rows(tree.children(of: nil) + tree.stranded, above: [])
        if !unplaced.isEmpty {
            result.append(.header(.unplacedTopics))
            if !collapsed.contains(.unplacedTopics) { result += unplaced.map { .foundTopic($0) } }
        }
        return result
    }

    /// Whether People lists people: not when it's narrowed by something only notes have.
    var listsPeople: Bool {
        place == store.peoplePlace && (!(isFiltering || showsOnlyUnread) || !filterText.words.isEmpty && !filterText.hasTerms)
    }

    /// Whether People is from A to Z with its letters: whole, and sorted by name.
    var showsPeopleLetters: Bool { store.peopleSort != .mentions && !isFiltering && !showsOnlyUnread && place == store.peoplePlace }

    /// People, in the sidebar: everyone the notes name, those in the most notes first or by
    /// name or surname; then the names that are no one's, and what else is in the folder.
    private func personRows(notes: [Note], named: (String) -> Bool, collapsed: Set<SidebarSection>) -> [SidebarRow] {
        let isNarrowed = isFiltering || showsOnlyUnread
        let listsPeople = listsPeople, index = store.peopleIndex, sort = store.peopleSort
        func found(_ names: [String]) -> [String] { !listsPeople ? [] : isNarrowed ? names.filter(named) : names }
        let people = found(index.people(by: sort)), organisations = found(index.others(by: sort))
        let own = Set((people + organisations).compactMap { store.pageNote(of: .person($0))?.id })
        let others = notes.filter { !own.contains($0.id) }
        var rows: [SidebarRow] = []
        let lettered = index.lettered(by: sort)
        rows.reserveCapacity(people.count + lettered.letters.count)
        // From A to Z, each letter's are under it, as notes are under their month.
        let starts = showsPeopleLetters ? Dictionary(uniqueKeysWithValues: lettered.starts.map { ($1, $0) }) : [:]
        for (at, name) in people.enumerated() {
            if let letter = starts[at] { rows.append(.dateGroup(letter, first: "")) }
            rows.append(.person(name))
        }
        if !organisations.isEmpty {
            // (Filtering, it's open, so what matches in it shows.)
            rows.append(.header(.otherNames))
            if isNarrowed || !collapsed.contains(.otherNames) { rows += organisations.map { .person($0) } }
        }
        guard !others.isEmpty else { return rows }
        guard !rows.isEmpty else { return placeNoteRows(others) }
        return rows + [.header(.notes)] + (collapsed.contains(.notes) ? [] : placeNoteRows(others))
    }

    /// What a row at the top level is called in the order they're dragged into; nil for Inbox and
    /// Trash, which stay first and last, and for what's unfolded beneath another. (A folder
    /// can be there twice: in the tree, and pinned.)
    func topKey(of row: SidebarRow) -> String? {
        guard case .place(let place, 0, let inTree) = row, place != .inbox, place != .trash else { return nil }
        return (!inTree && pins.contains(place) ? "pin:" : "") + place.key
    }

    /// The top level's rows in the order they've been dragged into, each with what's unfolded
    /// beneath it.
    private func arrangedAtTop(_ rows: [SidebarRow]) -> [SidebarRow] {
        guard store.sidebar.order != nil else { return rows }
        var first: [SidebarRow] = [], keys: [String] = [], groups: [String: [SidebarRow]] = [:]
        for row in rows {
            if let key = topKey(of: row), groups[key] == nil {
                keys.append(key)
                groups[key] = [row]
            } else if let key = keys.last {
                groups[key]?.append(row)
            } else {
                first.append(row)
            }
        }
        return first + store.sidebar.arranged(keys).flatMap { groups[$0] ?? [] }
    }

    /// A place's notes' rows. In a folder set to fold its older notes away, those only once
    /// asked for, after a row that says how many there are; not while anything filters them,
    /// when they may be just what's looked for. Tags heads every tagged note by its first tag.
    func placeNoteRows(_ notes: [Note]) -> [SidebarRow] {
        if place == .tags {
            let tags = store.tagsByNote, indexed = store.indexedTags
            var first: [Note.ID: String] = [:]
            for note in notes { if let tag = (tags[note.id] ?? indexed[note.id])?.first { first[note.id] = "#" + tag } }
            return Self.grouped(notes, by: "tags", values: first)
        }
        let look: SidebarSettings.FolderLook? = switch place {
        case .folder(let path): store.sidebar.folders[path]
        case .everything: store.sidebar.folders[""]
        default: nil
        }
        // Found by what's typed: those named with it first, then those that mention it.
        if !filterText.words.isEmpty {
            let inTitles = titleMatches
            let named = notes.filter { inTitles.contains($0.id) }
            if !named.isEmpty, named.count < notes.count {
                let mentioning = notes.filter { !inTitles.contains($0.id) }
                return [.dateGroup(SidebarRow.foundInTitles, first: named[0].id)] + (showsDays ? dayRows(named, of: notes) : named.map { .note($0.id) })
                    + [.dateGroup(SidebarRow.foundInText, first: mentioning[0].id)] + (showsDays ? dayRows(mentioning, of: notes) : mentioning.map { .note($0.id) })
            }
        }
        // (Found by words, the best matches stay first, bookmarked or not.)
        guard filterText.words.isEmpty else { return noteRows(notes) }
        let isFiltered = isFiltering || showsOnlyUnread
        func below(_ notes: [Note]) -> [SidebarRow] { isFiltered ? noteRows(notes) : foldingOlder(notes, look: look) }
        // Its bookmarked notes first, under a heading of their own, and not again below: with
        // filters on, those they leave.
        if listsBookmarksFirst {
            let bookmarks = store.bookmarkedIDs, marked = notes.filter { bookmarks.contains($0.id) }
            if !marked.isEmpty {
                let rest = notes.filter { !bookmarks.contains($0.id) }
                let top = [SidebarRow.dateGroup(SidebarRow.bookmarked, first: marked[0].id)] + marked.map { .note($0.id) }
                // (By date, the rest have headings already.)
                let heading: [SidebarRow] = showsDays || rest.isEmpty ? [] : [.dateGroup(SidebarSection.notes.title, first: rest[0].id)]
                let others = heading + (rest.isEmpty ? [] : below(rest))
                // Their band goes a little below the last: to the line over the next heading, or
                // with no heading next, over a gap of its own.
                if case .dateGroup? = others.first { return top + others }
                return top + [.dayBreak(first: SidebarRow.bookmarked)] + others
            }
        }
        return below(notes)
    }

    /// Whether the list has a folder's bookmarked notes at its top, under Bookmarks (if it has
    /// any): not while words are looked for, when the best matches are first.
    private var listsBookmarksFirst: Bool {
        guard store.listsBookmarksFirst, case .folder = place, !store.bookmarks.isEmpty else { return false }
        return filterText.words.isEmpty
    }

    /// The notes to mark as bookmarked, each on its row: not those under Bookmarks, nor in the
    /// Bookmarks place, where they all are.
    var notesMarkedBookmarked: Set<Note.ID> {
        place == .bookmarks || listsBookmarksFirst ? [] : store.bookmarkedIDs
    }

    /// A place's notes' rows, its older ones folded away if it's set to.
    private func foldingOlder(_ notes: [Note], look: SidebarSettings.FolderLook?) -> [SidebarRow] {
        guard let cutoff = look?.older.flatMap(ListDefinition.Recent.init(parsing:))?.cutoff(from: Date()) else { return noteRows(notes) }
        // By the date they're sorted by.
        let date = listedDate
        func isOlder(_ note: Note) -> Bool { (date(note) ?? .distantFuture) < cutoff }
        let older = notes.filter(isOlder)
        guard !older.isEmpty else { return noteRows(notes) }
        let shown = showsOlder.contains(place.key)
        return noteRows(notes.filter { !isOlder($0) }, of: notes) + [.older(older.count, shown: shown)] + (shown ? noteRows(older, of: notes) : [])
    }

    /// Whether a note is in the list for words typed that its title hasn't: its row says where
    /// they are. Reads the filter once, for asking of many.
    var showsMentions: (Note.ID) -> Bool {
        guard filterText.text != nil else { return { _ in false } }
        let worded = wordMatches, named = titleMatches
        return { id in worded.contains(id) && !named.contains(id) }
    }

    /// Notes under headings by a property's value (as `placeNoteRows` picks it), the headings in alphabetical order,
    /// those without it last; each heading's notes in their order.
    static func grouped(_ notes: [Note], by property: String, values: [Note.ID: String]) -> [SidebarRow] {
        let none = "No " + property.lowercased()
        var byLabel: [String: [Note]] = [:]
        for note in notes { byLabel[values[note.id].map(groupLabel) ?? none, default: []].append(note) }
        let labels = byLabel.keys.filter { $0 != none }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            + (byLabel[none] == nil ? [] : [none])
        return labels.flatMap { label -> [SidebarRow] in
            let group = byLabel[label] ?? []
            return [.dateGroup(label, first: group[0].id)] + group.map { .note($0.id) }
        }
    }

    /// A value as a heading: a link as its label or name (`[[Work]]` as Work).
    static func groupLabel(_ value: String) -> String {
        var label = value.trimmingCharacters(in: .whitespaces)
        if label.hasPrefix("[["), label.hasSuffix("]]") {
            label = String(label.dropFirst(2).dropLast(2))
            if let bar = label.firstIndex(of: "|") { label = String(label[label.index(after: bar)...]) }
        }
        return label.isEmpty ? value : label
    }

    /// Notes' rows: under headings by date, when the list shows dates that way and is sorted
    /// by a date.
    func noteRows(_ notes: [Note], of whole: [Note]? = nil) -> [SidebarRow] {
        // Recent keeps the order they were opened in, newest first, without dates.
        if showsDays { return dayRows(notes, of: whole) }
        return notes.map { .note($0.id) }
    }
}

/// The sidebar's list of folders, tags and notes: an AppKit table, so every row has its exact
/// height before it's drawn.
struct SidebarTable: NSViewRepresentable {
    @ObservedObject var model: VaultModel
    /// What it lists: the notes, or the folders and tags beside them.
    enum Content { case notes, places }
    let content: Content
    /// Room at the top below the column's top bar, for the filter controls (and the chips of
    /// what's filtering) pinned there; the list scrolls up beneath them, blurred with the bar.
    var topInset: CGFloat = 0
    /// Told whether the list has any notes, folders or tags in it (not only labels), when that
    /// changes: for "No matches", without working out the rows again.
    var onHasItems: ((Bool) -> Void)?
    /// Told how many notes the list shows, when that changes: for the count in the column's
    /// top bar, which says how many the filter leaves.
    var onNoteCount: ((Int) -> Void)?
    /// What filters the list (its terms, then what's typed). The filter isn't published by the
    /// model (see `FilterToolsState`), so it's handed in: a change updates the table.
    var filter: [String] = []
    /// Goes to the people under a letter, for the letters down the side of People.
    var letterJump: LetterJump?
    /// The folded sections, comma separated, each as the place it's folded in and its name
    /// (`folder:Projects|Notes`): folding a section in one place leaves it open in others. A
    /// name alone (as saved before) is one folded at the top level.
    @AppStorage("collapsedSidebarSections") var collapsedSections = UserDefaults.standard.object(forKey: "tagsSectionExpanded") as? Bool == false ? "Tags" : ""

    private var collapsedEntries: [String] { collapsedSections.split(separator: ",").map(String.init) }

    private static func entry(_ section: SidebarSection, in place: SidebarPlace) -> String {
        place.key + "|" + section.key
    }

    /// Where the sidebar is: the top level, always, for the tree.
    private var shownPlace: SidebarPlace { content == .places ? .allNotes : model.place }

    /// The sections folded where the sidebar is now.
    var collapsed: Set<SidebarSection> {
        let entries = Set(collapsedEntries)
        let place = shownPlace
        return Set((SidebarSection.fixed + model.store.sidebarProperties.map { .property($0) }).filter { section in
            // Topics not in the tree are folded unless they're unfolded: there can be many.
            if section == .unplacedTopics { return !entries.contains(Self.entry(section, in: place)) }
            return entries.contains(Self.entry(section, in: place)) || (place == .allNotes && entries.contains(section.key))
        })
    }

    /// Folders unfolded to show their subfolders, by path, one per line.
    @AppStorage("expandedSidebarFolders") var expandedFolders = ""

    var expanded: Set<String> { Set(expandedFolders.split(separator: "\n").map(String.init)) }

    func toggleExpanded(_ path: String) {
        var folders = expanded
        if folders.remove(path) == nil { folders.insert(path) }
        expandedFolders = folders.sorted().joined(separator: "\n")
    }

    /// Unfolds a folder or tag, or folds it; `deeply`, all the folders (or tags) inside it too.
    func setExpanded(_ open: Bool, _ place: SidebarPlace, deeply: Bool = false) {
        var folders = expanded
        func set(_ place: SidebarPlace) {
            let key = VaultModel.expansionKey(place)
            guard !key.isEmpty else { return }
            if open { folders.insert(key) } else { folders.remove(key) }
            if deeply { model.subplaces(of: place).forEach(set) }
        }
        set(place)
        expandedFolders = folders.sorted().joined(separator: "\n")
    }

    /// Unfolds a topic in the tree, or folds it; `deeply`, all those nested in it too.
    func setExpanded(_ open: Bool, topic: String, above: [String], deeply: Bool = false) {
        var keys = expanded
        func set(_ name: String, _ above: [String]) {
            guard !above.contains(name) else { return }
            let key = VaultModel.expansionKey(topic: name, above: above)
            if open { keys.insert(key) } else { keys.remove(key) }
            if deeply { model.store.topicTree.children(of: name).forEach { set($0, above + [name]) } }
        }
        set(topic, above)
        expandedFolders = keys.sorted().joined(separator: "\n")
    }

    /// Folds a section where the sidebar is now, or opens it again.
    func toggle(_ section: SidebarSection) {
        let place = shownPlace
        let entry = Self.entry(section, in: place)
        let wasCollapsed = collapsed.contains(section)
        // Drops this section's entries here, including the old form at the top level.
        var entries = collapsedEntries.filter { $0 != entry && !(place == .allNotes && $0 == section.key) }
        if wasCollapsed == (section == .unplacedTopics) { entries.append(entry) }
        collapsedSections = entries.joined(separator: ",")
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = SidebarTableView()
        table.emphasizesOnlyWithKeyboard = content == .places
        table.headerView = nil
        table.style = .sourceList
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.usesAutomaticRowHeights = false
        table.allowsEmptySelection = true
        // Several notes, with ⌘- and ⇧-click, to move, mark, bookmark or trash together.
        table.allowsMultipleSelection = content != .places
        table.addTableColumn(NSTableColumn(identifier: .init("main")))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.action = #selector(Coordinator.clicked(_:))
        table.registerForDraggedTypes([.string])
        // Moved onto a folder.
        table.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu

        // The note list scrolls up beneath its see-through top bar, as a note does,
        // and the lists with a filter field down beneath that, softly blurred.
        let scrollView = BarEdgeScrollView()
        // On the sidebar's material, the blur alone; on the page's colour, washed with it.
        scrollView.footWash = content == .notes ? .textBackgroundColor : nil
        // The tree scrolls up under the window buttons too, softly blurred.
        scrollView.softTop = content == .places
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = insets
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.wantsLayer = true
        context.coordinator.table = table
        if content != .places { scrollView.onScroll = { [weak coordinator = context.coordinator] in coordinator?.holdHeading() } }
        table.onWidthChange = { [weak coordinator = context.coordinator] in coordinator?.widthChanged() }
        table.onDragLeft = { [weak coordinator = context.coordinator] in coordinator?.dragLeft() }
        table.onUnfoldKey = { [weak coordinator = context.coordinator] open in coordinator?.unfoldKey(open) ?? false }
        table.selectedNoteIDs = { [weak coordinator = context.coordinator, weak table] in
            guard let coordinator, let table else { return [] }
            return coordinator.noteIDs(atRows: table.selectedRowIndexes)
        }
        if content != .places {
            model.filterTools.openTopNote = { [weak coordinator = context.coordinator] in coordinator?.openTopNote() }
            model.filterTools.takeKeyboard = { [weak table] in _ = table?.window?.makeFirstResponder(table) }
        }
        letterJump?.go = { [weak coordinator = context.coordinator] in coordinator?.scroll(toLetter: $0) }
        context.coordinator.update(animated: false)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.setInsets(insets, on: scrollView)
        context.coordinator.parent = self
        context.coordinator.update(animated: true)
    }

    private var insets: NSEdgeInsets {
        NSEdgeInsets(top: model.topBarHeight + topInset, left: 0, bottom: 0, right: content != .places && model.showsPeopleLetters ? LetterScrubber.room : 0)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
        var parent: SidebarTable
        weak var table: NSTableView?
        private var rows: [SidebarRow] = [] { didSet { markDays() } }

        /// Whether the list is by day, under months: worked out once an update, not for every row
        /// (what it comes from is slow to read).
        private var showsDays = false

        private func markDays() {
            showsDays = model.showsDays
            headingRows = holdsHeadings ? HeldHeading.rows(in: rows) : []
            bandRows = Self.bandRows(in: rows)
            (table as? SidebarTableView)?.heldRoom = holdsHeadings ? model.sidebarDensity.heldHeadingHeight : 0
        }

        // MARK: The band behind a folder's bookmarks

        /// The rows of a folder's bookmarks, listed first, with their heading; empty for none.
        private var bandRows = 0..<0
        private let band = BookmarkBand()

        private static func bandRows(in rows: [SidebarRow]) -> Range<Int> {
            guard case .dateGroup(SidebarRow.bookmarked, _)? = rows.first else { return 0..<0 }
            var end = 1
            while end < rows.count, case .note = rows[end] { end += 1 }
            if end < rows.count, rows[end] == .dayBreak(first: SidebarRow.bookmarked) { end += 1 }
            return 0..<end
        }

        /// Puts the band behind its rows as they are now, or takes it away.
        func placeBand() {
            guard let table, !bandRows.isEmpty, bandRows.upperBound <= table.numberOfRows else { return band.removeFromSuperview() }
            // Beneath every row, which the table adds above what it has.
            if band.superview !== table { table.addSubview(band, positioned: .below, relativeTo: nil) }
            let top = table.rect(ofRow: 0).minY
            var bottom = table.rect(ofRow: bandRows.upperBound - 1).maxY
            // Down to the next heading's line, and over it.
            if dividesAbove(bandRows.upperBound) { bottom += Self.groupLineRoom }
            let frame = NSRect(x: 0, y: top, width: table.bounds.width, height: bottom - top)
            if band.frame != frame {
                band.frame = frame
                band.needsDisplay = true
            }
        }

        /// Whether the headings are held at the top: months, or people's letters.
        private var holdsHeadings: Bool { showsDays || showsLetters }

        /// In a list by day, or of people from A to Z, the rows whose headings are held at its top as it scrolls (and
        /// those that end one's notes with something else).
        private var headingRows: [Int] = []
        private let heldHeading = HeldHeading()

        /// Holds the month of the notes at the top of the list there, until the next pushes it up.
        func holdHeading() {
            guard let table, let scrollView = table.enclosingScrollView as? BarEdgeScrollView,
                  holdsHeadings || heldHeading.superview != nil else { return }
            heldHeading.update(headings: rows.count == table.numberOfRows ? headingRows : [], rows: rows, height: model.sidebarDensity.heldHeadingHeight,
                               table: table, scrollView: scrollView)
        }

        /// Whether people are under their letters, as last shown.
        private var showsLetters: Bool { shownCellInputs?.showsLetters == true }

        /// Puts a letter (or the next with someone under it) at the top, just where it's held.
        func scroll(toLetter letter: String) {
            let index = model.store.peopleIndex.lettered(by: model.store.peopleSort)
            guard showsLetters, let table, let list = table.enclosingScrollView,
                  let letter = index.nearest(to: letter), let at = index.starts[letter], let before = index.letters.firstIndex(of: letter),
                  // (Past everyone before it, and their letters.)
                  case let row = at + before, row < min(rows.count, table.numberOfRows), case .dateGroup = rows[row] else { return }
            let clip = list.contentView, top = list.contentInsets.top
            let last = max(table.frame.height - clip.bounds.height + list.contentInsets.bottom, -top)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(table.rect(ofRow: row).maxY - model.sidebarDensity.heldHeadingHeight - top, last)))
            list.reflectScrolledClipView(clip)
        }

        private var shownPlace: SidebarPlace?
        private var isSyncingSelection = false
        /// The rows' heights, measured all at once whenever the rows or what their heights come
        /// from change, before the table is told: it asks for each row's from here (thousands of
        /// times on a reload), and rows whose height changed are spotted against them.
        private var shownHeights: [CGFloat] = []

        /// The count's row: a line of small type, a little room above it and below.
        static let countHeight: CGFloat = 26

        static func noteHeight(hasTags: Bool, density: VaultModel.SidebarDensity) -> CGFloat {
            hasTags ? LightLook.now.twoLineHeight(density: density) : LightLook.now.rowHeight(places: false, density: density)
        }

        /// In the sidebar's list of notes, comfortable, a note's whole
        /// title shows, on as many lines as it takes, its row growing to fit.
        private var wrapsTitles: Bool { parent.content != .places && model.sidebarDensity == .comfortable }

        /// The table's width when its rows' heights were last worked out.
        private var measuredWidth: CGFloat = 0
        /// How much more than one line each title takes, wrapped to a width: measured once,
        /// not again at every update (each switch of tab, say).
        private var titleExtras: [TitleMeasure: CGFloat] = [:]
        private struct TitleMeasure: Hashable { let title: String; let width: CGFloat }


        /// Titles wrap to the column's width, so a new width can change rows' heights.
        func widthChanged() {
            defer { placeBand() }
            guard let table, wrapsTitles, abs(table.bounds.width - measuredWidth) > 0.5 else { return }
            let notes = IndexSet(rows.indices.filter { if case .note = rows[$0] { true } else { false } })
            shownHeights = measuredHeights(in: table)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                table.noteHeightOfRows(withIndexesChanged: notes)
            }
            // Their titles are broken to the new width too.
            table.reloadData(forRowIndexes: notes, columnIndexes: [0])
            holdHeading()
        }

        init(_ parent: SidebarTable) { self.parent = parent }

        #if DEBUG
        /// The first rows, drawn off screen as the list shows them (at their heights, with the
        /// note open highlighted), for a picture while the screen is locked.
        func rowsPicture(_ count: Int, isDark: Bool) -> NSImage? {
            guard let table else { return nil }
            let width = table.bounds.width - SidebarTableView.rowInset * 2, inputs = shownCellInputs ?? CellInputs(collapsed: [], expanded: [])
            let view = VStack(spacing: 0) {
                ForEach(0..<min(count, rows.count), id: \.self) { row in
                    SidebarRowView(row: self.rows[row], model: self.model, collapsed: inputs.collapsed, expanded: inputs.expanded, hasArrows: inputs.hasArrows, wrapsTitles: self.wrapsTitles,
                                   rowWidth: width, dividesAbove: self.dividesAbove(row), showsDays: self.showsDays,
                                   showsLetters: self.showsLetters, isMarkedBookmarked: self.isMarkedBookmarked(row), isAfterBand: self.isAfterBand(row))
                        .frame(width: width, height: table.rect(ofRow: row).height)
                        .background(table.selectedRow == row ? Color.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: 8))
                }
            }
            .padding(12)
            .background(isDark ? Color(white: 0.12) : .white)
            .environment(\.colorScheme, isDark ? .dark : .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return renderer.nsImage
        }
        #endif

        var model: VaultModel { parent.model }

        /// Rebuilds the rows. Moving to another place slides the list: in from the right when
        /// going deeper, from the left when going back up.
        func update(animated: Bool) {
            guard let table else { return }
            defer {
                placeBand()
                holdHeading()
                if awaitedTop != nil { DispatchQueue.main.async { [weak self] in self?.openAwaitedTop() } }
            }
            watchFocus(in: table.window)
            today = Calendar.current.startOfDay(for: Date())
            // Read once (each is worked out from a saved string), for the rows and their cells.
            var cellInputs = CellInputs(collapsed: parent.collapsed, expanded: parent.expanded, showsLetters: parent.content != .places && model.showsPeopleLetters)
            let newRows = model.sidebarRows(collapsed: cellInputs.collapsed, expanded: cellInputs.expanded, content: parent.content)
            cellInputs.hasArrows = newRows.contains {
                guard case .place(let place, let depth, let inTree) = $0 else { return false }
                return depth > 0 || hasArrow(place, inTree: inTree)
            }
            let arrowsChanged = shownCellInputs != nil && cellInputs.hasArrows != shownCellInputs?.hasArrows
            let cellsChanged = cellInputs != shownCellInputs, lettersChanged = cellInputs.showsLetters != showsLetters
            // The letters down the side of People are in the scroll bar's place.
            if lettersChanged { table.enclosingScrollView?.hasVerticalScroller = !cellInputs.showsLetters }
            shownCellInputs = cellInputs
            // How many notes show is in the column's top bar, under its name.
            if parent.content == .notes {
                let count = newRows.count { if case .note = $0 { true } else if case .trashed = $0 { true } else { false } }
                if count != shownNoteCount {
                    shownNoteCount = count
                    let report = parent.onNoteCount
                    DispatchQueue.main.async { report?(count) }
                }
            }
            let hasItems = newRows.contains(where: \.isItem)
            if hasItems != shownHasItems {
                shownHasItems = hasItems
                // After this update: it changes the view that's being updated.
                let report = parent.onHasItems
                DispatchQueue.main.async { report?(hasItems) }
            }
            // The tree doesn't move with the place it shows.
            let place = parent.content == .places ? SidebarPlace.allNotes : model.place
            let placeChanged = shownPlace != nil && shownPlace != place
            // The first folder in a folder, or the last one gone: the rows make room for arrows,
            // or close it up. Each row in view is shown again in the cell it has, so it slides;
            // made again, as below, it might get another's cell, and would jump.
            let slides = arrowsChanged && animated && !placeChanged && parent.content == .places
            // What the rows' heights come from: if none of it has changed, nor have they.
            let heightInputs = heightInputs(for: table)
            defer { shownHeightInputs = heightInputs }
            if slides, newRows == rows {
                shownPlace = place
                syncSelection()
                reshow(in: table)
                return
            }
            if !placeChanged, newRows == rows, heightInputs == shownHeightInputs {
                // Same rows, made from the same notes: only the selection, or how sections and
                // folders are folded, can have changed. Each row watches the model, so it
                // redraws itself for anything else; made again, only if what it's handed changed
                // (a filter keystroke that leaves the list as it was costs nothing here).
                let wasSelected = table.selectedRow
                shownPlace = place
                syncSelection()
                let visible = table.rows(in: table.visibleRect).toIndexSet
                if cellsChanged {
                    table.reloadData(forRowIndexes: visible, columnIndexes: [0])
                } else if table.selectedRow != wasSelected {
                    // The rows coming on and off the highlight.
                    let both = IndexSet([wasSelected, table.selectedRow].filter { $0 >= 0 }).intersection(visible)
                    if !both.isEmpty { table.reloadData(forRowIndexes: both, columnIndexes: [0]) }
                }
                return
            }
            if !placeChanged, cellsChanged, !lettersChanged, heightInputs == shownHeightInputs || slides,
               let folding = Self.foldingChange(from: rows, to: newRows) {
                // A section or folder folded or unfolded: its rows slide in or out below it,
                // rather than the whole list being made again at once.
                Trace.mark("sidebar folding: \(folding.range) of \(newRows.count) rows")
                rows = newRows
                let context = heightContext(for: table), lines = secondLines(), marked = model.notesMarkedBookmarked
                NSAnimationContext.runAnimationGroup { animation in
                    animation.duration = animated && !Motion.isReduced ? 0.2 : 0
                    switch folding {
                    case .inserted(let range):
                        shownHeights.insert(contentsOf: range.map { measuredHeight(ofRow: $0, in: table, context, secondLines: lines, marked: marked) }, at: range.lowerBound)
                        table.insertRows(at: IndexSet(integersIn: range), withAnimation: animated && !Motion.isReduced ? [.slideDown, .effectFade] : [])
                    case .removed(let range):
                        shownHeights.removeSubrange(range)
                        table.removeRows(at: IndexSet(integersIn: range), withAnimation: animated && !Motion.isReduced ? [.slideUp, .effectFade] : [])
                    }
                }
                // The row folded or unfolded, for its arrow.
                let above = (folding.range.lowerBound - 1)
                if slides {
                    reshow(in: table)
                } else if rows.indices.contains(above) {
                    table.reloadData(forRowIndexes: [above], columnIndexes: [0])
                }
                shownPlace = place
                syncSelection()
                return
            }
            if !placeChanged, newRows == rows {
                markDays()
                // Same rows: refresh their contents, and let any that gained or lost a tags
                // line grow or shrink smoothly rather than jump.
                let heights = measuredHeights(in: table)
                let changed = IndexSet(heights.indices.filter { heights[$0] != shownHeights[safe: $0] })
                shownHeights = heights
                table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<rows.count), columnIndexes: [0])
                if !changed.isEmpty {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = animated && !Motion.isReduced ? 0.25 : 0
                        context.allowsImplicitAnimation = true
                        table.noteHeightOfRows(withIndexesChanged: changed)
                    }
                }
                shownPlace = place
                syncSelection()
                return
            }
            rows = newRows
            // Measured once, before the table asks for each.
            shownHeights = measuredHeights(in: table)
            table.reloadData()
            if placeChanged { table.scrollRowToVisible(0) }
            shownPlace = place
            syncSelection()
        }

        // MARK: From the search field

        /// What was being looked for when the top note was asked for before the index had
        /// answered: opened once it has. (Until then the top could be another note.)
        private var awaitedTop: FilterText?

        /// Opens the first note found and moves the keyboard to the list, for ↑ and ↓ to carry on
        /// from. With nothing filtering, the note picked already stays. With none found, the
        /// keyboard stays where it is.
        func openTopNote() {
            awaitedTop = nil
            guard let table, let window = table.window else { return }
            if model.isAwaitingTopMatch {
                awaitedTop = model.filterText
                return
            }
            // The rows for what's just been typed.
            update(animated: false)
            guard let top = rows.firstIndex(where: { $0.noteID != nil }) else { return }
            window.makeFirstResponder(table)
            if !model.isFiltering, table.selectedRow >= 0 { return }
            if !model.listSelection.isEmpty { model.listSelection = [] }
            table.selectRowIndexes([top], byExtendingSelection: false)
            table.scrollRowToVisible(0) // Its heading too.
        }

        private func openAwaitedTop() {
            guard let awaited = awaitedTop else { return }
            // Not if more's been typed since, or the keyboard has gone elsewhere.
            guard awaited == model.filterText, model.filterTools.isTyping else { return awaitedTop = nil }
            if !model.isAwaitingTopMatch { openTopNote() }
        }

        enum FoldingChange {
            case inserted(Range<Int>), removed(Range<Int>)
            var range: Range<Int> { switch self { case .inserted(let r), .removed(let r): r } }
        }

        /// How the rows differ, if only by one run of rows put in or taken out (a section or
        /// folder unfolded or folded), up to a few hundred: more are made at once, unanimated.
        static func foldingChange(from old: [SidebarRow], to new: [SidebarRow]) -> FoldingChange? {
            guard old.count != new.count, !old.isEmpty else { return nil }
            let (short, long) = old.count < new.count ? (old, new) : (new, old)
            guard long.count - short.count <= 300 else { return nil }
            var prefix = 0
            while prefix < short.count, short[prefix] == long[prefix] { prefix += 1 }
            var suffix = 0
            while suffix < short.count - prefix, short[short.count - 1 - suffix] == long[long.count - 1 - suffix] { suffix += 1 }
            guard prefix + suffix == short.count else { return nil }
            let range = prefix..<(long.count - suffix)
            return old.count < new.count ? .inserted(range) : .removed(range)
        }

        /// Whether the place shown was picked from Pinned rather than the tree below. A pinned
        /// place is in both; this says which copy to highlight, so only one ever is.
        private var pickedFromPins = false

        /// The section a row is in (nil for the top rows, which have no label).
        /// The labelled section a row is in (nil for one with no label: the special places at
        /// the top, and folders or tags shown one at a time).
        private func section(ofRow row: Int) -> SidebarSection? {
            for index in stride(from: row, through: 0, by: -1) {
                if case .header(let section) = rows[index] { return section }
                if case .divider = rows[index] { return nil }
            }
            return nil
        }

        /// The tree's row for the place shown.
        private var placeRow: Int? {
            let matches = rows.indices.filter { index in
                // (The top level is Inbox.)
                if case .place(let place, _, _) = rows[index] { return place == (model.place == .allNotes ? .inbox : model.place) }
                return false
            }
            let pinned = matches.filter { section(ofRow: $0) == .pinned }
            let tree = matches.filter { section(ofRow: $0) != .pinned }
            return pickedFromPins ? (pinned.first ?? tree.first) : (tree.first ?? pinned.first)
        }

        private func syncSelection() {
            guard let table else { return }
            isSyncingSelection = true
            defer { isSyncingSelection = false }
            if parent.content == .places {
                if let row = placeRow {
                    if table.selectedRow != row { table.selectRowIndexes([row], byExtendingSelection: false) }
                } else if table.selectedRow >= 0 {
                    table.deselectAll(nil)
                }
                return
            }
            if model.listSelection.count > 1 {
                // Several picked: those of them still in the list.
                let picked = IndexSet(model.listSelection.compactMap { rows.firstIndex(of: .note($0)) })
                if table.selectedRowIndexes != picked { table.selectRowIndexes(picked, byExtendingSelection: false) }
            } else if let id = model.selection, model.place == .tags || model.place == model.store.peoplePlace,
                      let page = (Subject(pageID: id) ?? model.shownNote(id).flatMap(model.store.subject(of:)))?.pageID,
                      let first = rows.firstIndex(where: { $0.noteID?.lowercased() == page.lowercased() }) {
                // One in the list twice (a loop, by hand): the one picked stays picked.
                let isPicked = rows.indices.contains(table.selectedRow) && rows[table.selectedRow].noteID?.lowercased() == page.lowercased()
                let row = isPicked ? table.selectedRow : first
                if table.selectedRowIndexes != [row] { table.selectRowIndexes([row], byExtendingSelection: false) }
            } else if let id = model.selection, let row = rows.firstIndex(of: .note(id)) {
                if table.selectedRowIndexes != [row] { table.selectRowIndexes([row], byExtendingSelection: false) }
            } else if table.selectedRow >= 0 {
                table.deselectAll(nil)
            }
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        /// The rows' heights, as measured for the rows now shown (see `shownHeights`).
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            shownHeights[safe: row] ?? measuredHeight(ofRow: row, in: tableView, heightContext(for: tableView), secondLines: secondLines(), marked: model.notesMarkedBookmarked)
        }

        /// Whether a note has a line under its title (its day, its kind's detail, or tags), as
        /// `VaultModel.listSecondLine` would give, without making the line: what it comes from
        /// read once for all the rows.
        private func secondLines() -> (Note.ID) -> Bool {
            // (Each a published property, slow to read: read once, not for each row.)
            let looks = model.store.listLooks, showsTags = model.showsTagsInList
            let tags = showsTags ? model.store.tagsByNote : [:], indexed = showsTags ? model.store.indexedTags : [:]
            let mentions = model.showsMentions, notes = showsDays ? model.store.notesByID : [:], day = model.dayUnderTitle
            return { id in
                if mentions(id) { return true }
                if let note = notes[id], day(note) != nil { return true }
                if let detail = looks[id]?.detail, detail.count > 1 || detail.first?.isEmpty == false { return true }
                // As `VaultStore.listTags(for:)` finds them.
                return showsTags && !(tags[id] ?? indexed[id] ?? []).isEmpty
            }
        }

        /// What every note row's height depends on besides the note: read from the model once
        /// for all the rows, not again for each of thousands.
        private struct HeightContext: Equatable {
            let width: CGFloat
            let wraps: Bool
            let density: VaultModel.SidebarDensity
            let dateStyle: VaultModel.ListDateStyle
            let sort: NoteSort
            let listDate: VaultModel.ListDate
            /// Dates show differently from one day to the next (a time today, a weekday after).
            let day: Date
            /// Whether days are down the side, and if they're what the notes are sorted by.
            let days: [Bool]
        }

        /// The words typed and how many notes have them: a note found by its text has a line
        /// under its title for where.
        private var wordsStamp: String {
            let words = model.filterText.words
            return words.isEmpty ? "" : "\(words)|\(model.wordMatches.count)"
        }

        private func heightContext(for tableView: NSTableView) -> HeightContext {
            HeightContext(width: tableView.bounds.width, wraps: wrapsTitles, density: model.sidebarDensity, dateStyle: model.listDateStyle,
                          sort: model.sort, listDate: model.listDate, day: today, days: [model.showsDays, model.sortsByDay])
        }

        private func heightInputs(for tableView: NSTableView) -> HeightInputs {
            HeightInputs(version: model.store.listVersion, width: tableView.bounds.width, wraps: wrapsTitles,
                         density: model.sidebarDensity, dateStyle: model.listDateStyle, sort: model.sort,
                         listDate: model.listDate, showsTags: model.showsTagsInList, day: today, days: [model.showsDays, model.sortsByDay], words: wordsStamp, marked: model.notesMarkedBookmarked)
        }

        /// Every row's height, for the rows as they are now. A note's is looked up, while
        /// nothing it comes from has changed: thousands come back at once when a filter is
        /// cleared, and each would otherwise be worked out again.
        private func measuredHeights(in tableView: NSTableView) -> [CGFloat] {
            // (What's typed changes only which notes have a line for where it was found: each
            // height is kept, with that line and without.)
            var inputs = heightInputs(for: tableView)
            inputs.words = ""
            // (Nor for a ribbon: the few notes with a bookmark are left out of what's kept.)
            inputs.marked = []
            if inputs != noteHeightsInputs {
                noteHeights = [:]
                mentionHeights = [:]
                noteHeights.reserveCapacity(rows.count)
                noteHeightsInputs = inputs
            }
            let context = heightContext(for: tableView), secondLines = secondLines(), mentions = model.showsMentions
            let marked = model.notesMarkedBookmarked, bookmarked = model.store.bookmarkedIDs
            return rows.indices.map { row in
                guard case .note(let id) = rows[row], !bookmarked.contains(id) else {
                    return measuredHeight(ofRow: row, in: tableView, context, secondLines: secondLines, marked: marked)
                }
                let isMention = mentions(id)
                if let known = isMention ? mentionHeights[id] : noteHeights[id] { return known }
                let height = measuredHeight(ofRow: row, in: tableView, context, secondLines: secondLines, marked: marked)
                if isMention { mentionHeights[id] = height } else { noteHeights[id] = height }
                return height
            }
        }

        /// Each note's row height, for `noteHeightsInputs`.
        private var noteHeights: [Note.ID: CGFloat] = [:]
        private var mentionHeights: [Note.ID: CGFloat] = [:]
        private var noteHeightsInputs: HeightInputs?

        private func measuredHeight(ofRow index: Int, in tableView: NSTableView, _ context: HeightContext,
                                    secondLines hasSecondLine: (Note.ID) -> Bool, marked: Set<Note.ID>) -> CGFloat {
            let density = context.density
            func row(places: Bool) -> CGFloat { LightLook.now.rowHeight(places: places, density: density) }
            switch rows[index] {
            case .dateGroup: return (holdsHeadings ? density.heldHeadingHeight : density.headerHeight) + (dividesAbove(index) ? Self.groupLineRoom : 0)
            case .header(.unplacedTopics): return row(places: false) + 14
            case .header: return density.headerHeight
            case .topic(_, let above): return SidebarRowView.topicHeight(depth: above.count, density: density)
            case .foundTopic(let name, _): return SidebarRowView.topicHeight(depth: 1, density: density) + (model.store.topicTree.parent(of: name) == nil ? 0 : 13)
            case .divider: return density.dividerHeight
            case .dayBreak: return Self.groupLineRoom
            case .place: return row(places: parent.content != .notes)
            case .person, .trashed, .image: return row(places: false)
            case .count: return Self.countHeight
            case .older: return row(places: false)
            case .note(let id):
                // Two lines only for a note that has something under its title: its kind's
                // detail, or tags.
                let hasTags = hasSecondLine(id)
                guard let note = model.note(id) else { return Self.noteHeight(hasTags: hasTags, density: density) }
                let key = RowHeight(title: note.title, modified: note.modified, created: note.created, isDownloaded: note.isDownloaded,
                                    hasTags: hasTags, isMarked: marked.contains(id), context: context)
                if let known = rowHeights[id], known.key == key { return known.height }
                let height = Self.noteHeight(hasTags: hasTags, density: density) + (context.wraps ? extraTitleHeight(note, isMarked: key.isMarked, in: tableView) : 0)
                rowHeights[id] = (key, height)
                return height
            }
        }

        private var shownHasItems: Bool?
        private var shownNoteCount: Int?

        // MARK: Insets

        private var targetInsets: NSEdgeInsets?
        private var insetLink: CADisplayLink?
        private var insetStart = NSEdgeInsets(), insetBegan: CFTimeInterval = 0
        private weak var insetScrollView: NSScrollView?
        #if DEBUG
        private var insetFrames: [CFTimeInterval] = []
        #endif

        /// Sets the scroll view's insets. A change at the top of the note list (its filter tools
        /// sliding down or up, a line of chips coming or going) moves the notes with it, on the
        /// tools' curve and time, rather than jumping: an inset isn't animatable by AppKit or
        /// SwiftUI, so it's stepped each frame.
        func setInsets(_ target: NSEdgeInsets, on scrollView: NSScrollView) {
            guard !NSEdgeInsetsEqual(targetInsets ?? scrollView.contentInsets, target) else { return }
            targetInsets = target
            let current = scrollView.contentInsets
            guard parent.content == .notes, !Motion.isReduced, scrollView.window != nil, current.bottom == target.bottom,
                  abs(current.top - target.top) > 0.5 else {
                insetLink?.invalidate()
                insetLink = nil
                scrollView.contentInsets = target
                return
            }
            insetStart = current
            insetBegan = CACurrentMediaTime()
            #if DEBUG
            insetFrames = []
            #endif
            insetScrollView = scrollView
            if insetLink == nil {
                let link = scrollView.displayLink(target: self, selector: #selector(stepInsets(_:)))
                link.add(to: .main, forMode: .common)
                insetLink = link
            }
        }

        @objc private func stepInsets(_ link: CADisplayLink) {
            guard let scrollView = insetScrollView, let target = targetInsets else {
                link.invalidate()
                insetLink = nil
                return
            }
            let t = min(1, (CACurrentMediaTime() - insetBegan) / VaultModel.filterToolsDuration)
            // Ease in and out, as SwiftUI's `.easeInOut` does the tools.
            let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            var insets = target
            insets.top = insetStart.top + (target.top - insetStart.top) * eased
            let clip = scrollView.contentView, wasAtTop = clip.bounds.minY <= -scrollView.contentInsets.top + 1
            scrollView.contentInsets = insets
            // AppKit moves the notes with it by whole pixels, and what it rounds off adds up over
            // the slide: at the top, they'd end a little short of it (or past it).
            if wasAtTop, clip.bounds.minY != -insets.top {
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: -insets.top))
                scrollView.reflectScrolledClipView(clip)
            }
            #if DEBUG
            insetFrames.append(CACurrentMediaTime())
            #endif
            if t >= 1 {
                link.invalidate()
                insetLink = nil
                #if DEBUG
                let gaps = zip(insetFrames.dropFirst(), insetFrames).map { ($0 - $1) * 1000 }
                Trace.mark("inset slide: \(insetFrames.count) frames, longest gap \(String(format: "%.1f", gaps.max() ?? 0)) ms")
                #endif
            }
        }

        /// Each note's row height, and what it was worked out from: worked out again only
        /// when one of those changes, not for every row at every update (each switch of tab).
        private var rowHeights: [Note.ID: (key: RowHeight, height: CGFloat)] = [:]
        /// What a note's row's height comes from: of the note, what the row shows (its title,
        /// its date, whether it's here or in iCloud), not the whole note (comparing its URL, for
        /// each of thousands of rows, was slow).
        private struct RowHeight: Equatable {
            let title: String
            let modified: Date
            let created: Date
            let isDownloaded: Bool
            let hasTags: Bool
            let isMarked: Bool
            let context: HeightContext
        }
        private struct HeightInputs: Equatable {
            let version: Int
            let width: CGFloat
            let wraps: Bool
            let density: VaultModel.SidebarDensity
            let dateStyle: VaultModel.ListDateStyle
            let sort: NoteSort
            let listDate: VaultModel.ListDate
            let showsTags: Bool
            let day: Date
            let days: [Bool]
            var words: String
            /// The notes with a ribbon on their rows, which leaves their titles less room.
            var marked: Set<Note.ID>
        }
        private var shownHeightInputs: HeightInputs?
        /// What a row's view is handed by the table, beyond its row and the model it watches
        /// (which redraws it by itself): if none of it has changed, the rows needn't be made again.
        private struct CellInputs: Equatable {
            let collapsed: Set<SidebarSection>
            let expanded: Set<String>
            var showsLetters = false
            /// Whether the places leave room for arrows (`SidebarRowView.hasArrows`).
            var hasArrows = false
        }
        private var shownCellInputs: CellInputs?
        /// The start of today, looked up once an update rather than for every row.
        private var today = Calendar.current.startOfDay(for: Date())

        /// How much more than one line a note's title takes, wrapped.
        private func extraTitleHeight(_ note: Note, isMarked: Bool, in tableView: NSTableView) -> CGFloat {
            guard wrapsTitles else { return 0 }
            measuredWidth = tableView.bounds.width
            let width = SidebarNoteRow.titleWidth(of: note, model: model, showsDays: showsDays, isMarkedBookmarked: isMarked, rowWidth: tableView.bounds.width - SidebarTableView.rowInset * 2)
            let measure = TitleMeasure(title: note.title, width: width)
            if let extra = titleExtras[measure] { return extra }
            let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let height = (note.title as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                                               options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                               attributes: [.font: font]).height
            let line = font.ascender - font.descender + font.leading
            // Each line after the first, with the room the row puts between wrapped lines.
            let lines = max(1, (height / line).rounded())
            let extra = ceil((lines - 1) * (line + SidebarNoteRow.wrappedLineSpacing))
            titleExtras[measure] = extra
            return extra
        }

        /// Whether a click (or the keyboard) may pick a row. (Called from the proposed
        /// selection below: with that method, AppKit never asks `shouldSelectRow`.)
        private func canSelect(_ row: Int, in tableView: NSTableView) -> Bool {
            guard rows.indices.contains(row) else { return false }
            if parent.content == .places {
                // A folder or tag, unless the press is on its unfold arrow, which only unfolds
                // it (see `clicked`): judged from where the button went down.
                guard case .place(let place, let depth, let inTree) = rows[row] else { return false }
                guard let press = (tableView as? SidebarTableView)?.pressLocation else { return true }
                return !(hasArrow(place, inTree: inTree) && clickedArrow(row: row, depth: depth, in: tableView, at: press))
            }
            guard rows[row].noteID != nil else { return false }
            // A press on a tag's arrow only unfolds it.
            if case .topic(let name, let above) = rows[row], topicUnfolds(name), let press = (tableView as? SidebarTableView)?.pressLocation,
               clickedArrow(ofTag: row, depth: above.count, in: tableView, at: press) { return false }
            // ⌥⌘-click opens the note beside this one instead (see `clicked`).
            return !Self.opensToTheSide
        }

        /// A ⌥⌘-click on a note: it opens beside this one. (⌘- and ⇧-click pick several, as in
        /// Finder.)
        static var opensToTheSide: Bool {
            guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(event.type) else { return false }
            return event.modifierFlags.intersection([.command, .option, .shift, .control]) == [.command, .option]
        }

        /// Only rows that may be picked (see `canSelect`); if none, the selection stays as it
        /// is. Several rows only ever notes: a ⇧-click across a date's label or a section's
        /// heading leaves them out.
        func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet {
            let allowed = proposed.filteredIndexSet { canSelect($0, in: tableView) }
            if allowed.isEmpty { return proposed.isEmpty ? proposed : tableView.selectedRowIndexes }
            guard allowed.count > 1 else { return allowed }
            // (Tags are opened one at a time.)
            let notes = allowed.filteredIndexSet { row in Subject(pageID: rows[row].noteID) == nil && rows[row].noteID != nil }
            if notes.isEmpty, parent.content != .places { return tableView.selectedRowIndexes }
            return notes.isEmpty ? allowed : notes
        }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SidebarTableRowView() }

        // MARK: Emphasis

        private var focusObservation: NSKeyValueObservation?
        private var keyObservers: [NSObjectProtocol] = []

        /// Watches where the keyboard is and whether the window is in front, which decide
        /// whether the selection is blue.
        func watchFocus(in window: NSWindow?) {
            guard let window, focusObservation == nil else { return }
            focusObservation = window.observe(\.firstResponder) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshEmphasis() }
            }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                keyObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshEmphasis() }
                })
            }
        }

        private func refreshEmphasis() {
            table?.enumerateAvailableRowViews { rowView, _ in (rowView as? SidebarTableRowView)?.refreshEmphasis() }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("row")
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? HostingCell ?? HostingCell()
            cell.identifier = identifier
            cell.alphaValue = 1 // Hidden, if it was a heading held at the top.
            cell.show(rowView(row, in: tableView))
            return cell
        }

        private func rowView(_ row: Int, in tableView: NSTableView) -> SidebarRowView {
            let inputs = shownCellInputs ?? CellInputs(collapsed: parent.collapsed, expanded: parent.expanded)
            return SidebarRowView(row: rows[row], model: model, collapsed: inputs.collapsed, expanded: inputs.expanded, hasArrows: inputs.hasArrows,
                                  wrapsTitles: wrapsTitles, rowWidth: tableView.bounds.width - SidebarTableView.rowInset * 2,
                                  dividesAbove: dividesAbove(row), showsDays: showsDays, showsLetters: showsLetters,
                                  isMarkedBookmarked: isMarkedBookmarked(row), isAfterBand: isAfterBand(row))
        }

        /// Shows every row there's a cell for again, in that cell, so what moves in it can slide.
        private func reshow(in table: NSTableView) {
            table.enumerateAvailableRowViews { rowView, row in
                guard self.rows.indices.contains(row), let cell = rowView.view(atColumn: 0) as? HostingCell else { return }
                cell.show(self.rowView(row, in: table), sliding: true)
            }
        }

        /// Whether a date's label has a line above it, to part its notes from the group before:
        /// only after another group's notes, not at the top of the list or under a label.
        private func dividesAbove(_ row: Int) -> Bool {
            guard row > 0, row < rows.count, case .dateGroup = rows[row] else { return false }
            switch rows[row - 1] {
            case .note, .person: return true
            default: return false
            }
        }

        /// The heading after a folder's bookmarks: the foot of their band is the line above it.
        private func isAfterBand(_ row: Int) -> Bool { !bandRows.isEmpty && row == bandRows.upperBound }

        private func isMarkedBookmarked(_ row: Int) -> Bool {
            guard case .note(let id) = rows[row] else { return false }
            return model.notesMarkedBookmarked.contains(id)
        }

        /// The room above a date's label taken by its line.
        static let groupLineRoom: CGFloat = 8

        /// The notes at these rows (rows for folders and tags left out).
        func noteIDs(atRows indexes: IndexSet) -> [Note.ID] {
            indexes.compactMap { rows.indices.contains($0) ? rows[$0].noteID : nil }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let table, table.selectedRow >= 0 else { return }
            if parent.content != .places, table.selectedRowIndexes.count > 1 {
                // Several picked: the open note stays; they're what the commands act on.
                model.listSelection = table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].noteID : nil }
                return
            }
            if !model.listSelection.isEmpty { model.listSelection = [] }
            if case .place(let place, _, _) = rows[table.selectedRow], parent.content == .places {
                pickedFromPins = section(ofRow: table.selectedRow) == .pinned
                model.browse(place)
                return
            }
            guard let id = rows[table.selectedRow].noteID else { return }
            // Found by its text: opened there.
            if case .note = rows[table.selectedRow], model.showsMentions(id), let place = SearchPlace(typed: model.filterText.words) {
                EditorSession.reveal(.match(place), in: id)
            }
            model.selectFromList(model.store.opened(id))
        }

        /// → and ← on the selected folder or tag, as in Finder: → unfolds it, or if it's open
        /// moves to the first thing inside; ← folds it, or if it's folded moves to the folder
        /// it's in. With ⌥, all that's inside unfolds or folds too.
        func unfoldKey(_ open: Bool) -> Bool {
            if let table, rows.indices.contains(table.selectedRow), case .topic(let name, let above) = rows[table.selectedRow] {
                let deeply = NSApp.currentEvent?.modifierFlags.contains(.option) == true, row = table.selectedRow
                let isOpen = parent.expanded.contains(VaultModel.expansionKey(topic: name, above: above))
                if topicUnfolds(name), isOpen != open || deeply {
                    parent.setExpanded(open, topic: name, above: above, deeply: deeply)
                } else if open, isOpen, rows.indices.contains(row + 1) {
                    table.selectRowIndexes([row + 1], byExtendingSelection: false)
                } else if !open, let last = above.last, let up = rows[..<row].lastIndex(of: .topic(last, above: Array(above.dropLast()))) {
                    table.selectRowIndexes([up], byExtendingSelection: false)
                    table.scrollRowToVisible(up)
                }
                return true
            }
            guard let table, rows.indices.contains(table.selectedRow),
                  case .place(let place, let depth, let inTree) = rows[table.selectedRow], inTree else { return false }
            let deeply = NSApp.currentEvent?.modifierFlags.contains(.option) == true
            let isOpen = parent.expanded.contains(VaultModel.expansionKey(place))
            let unfolds = hasArrow(place, inTree: inTree)
            if open {
                guard unfolds else { return true }
                if isOpen && !deeply {
                    select(row: table.selectedRow + 1, in: table)
                } else {
                    parent.setExpanded(true, place, deeply: deeply)
                }
            } else if unfolds && (isOpen || deeply) {
                parent.setExpanded(false, place, deeply: deeply)
            } else if depth > 0, let up = rows[..<table.selectedRow].lastIndex(where: {
                if case .place(_, let d, true) = $0 { return d < depth } else { return false }
            }) {
                select(row: up, in: table)
            }
            return true
        }

        private func select(row: Int, in table: NSTableView) {
            guard rows.indices.contains(row), case .place = rows[row] else { return }
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }

        private func topicUnfolds(_ name: String) -> Bool { !model.store.topicTree.children(of: name).isEmpty }

        /// Whether a folder or tag unfolds from an arrow before its icon.
        private func hasArrow(_ place: SidebarPlace, inTree: Bool) -> Bool {
            SidebarRowView.unfolds(place, inTree: inTree, model: model)
        }

        @objc func clicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard rows.indices.contains(row) else { return }
            switch rows[row] {
            case .place(let place, let depth, let inTree) where hasArrow(place, inTree: inTree)
                && clickedArrow(row: row, depth: depth, in: sender):
                // The arrow only unfolds (or folds): it doesn't pick the folder. With ⌥, all
                // that's inside it unfolds (or folds) too, as in Finder.
                if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
                    parent.setExpanded(!parent.expanded.contains(VaultModel.expansionKey(place)), place, deeply: true)
                } else {
                    parent.toggleExpanded(VaultModel.expansionKey(place))
                }
            case .topic(let name, let above) where topicUnfolds(name) && clickedArrow(ofTag: row, depth: above.count, in: sender):
                let isOpen = parent.expanded.contains(VaultModel.expansionKey(topic: name, above: above))
                parent.setExpanded(!isOpen, topic: name, above: above, deeply: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
            case .topic(let name, _) where Self.opensToTheSide, .foundTopic(let name, _) where Self.opensToTheSide:
                model.openToTheSide(model.pageID(ofTag: name))
            case .person(let name) where Self.opensToTheSide:
                model.openToTheSide(model.store.opened(Subject.person(name).pageID))
            case .place(let place, _, _):
                // The tree browses as its selection changes (by click or arrow key).
                if parent.content != .places { model.browse(place) }
            case .note(let id) where Self.opensToTheSide:
                model.openToTheSide(id)
            case .older:
                let key = model.place.key
                if model.showsOlder.contains(key) { model.showsOlder.remove(key) } else { model.showsOlder.insert(key) }
            case .header(let section):
                // The sort label at the section's right edge opens its menu; the rest of the
                // row folds the section. (It's drawn in a view that takes no clicks, so the
                // table sees them all.)
                if let menu = sortMenu(for: section), clickedSortLabel(row: row, section: section, in: sender) {
                    let point = sender.convert(NSApp.currentEvent?.locationInWindow ?? .zero, from: nil)
                    menu.popUp(positioning: nil, at: NSPoint(x: point.x, y: sender.rect(ofRow: row).maxY), in: sender)
                } else {
                    parent.toggle(section)
                }
            default: break
            }
        }

        /// Whether the click was on a section's sort label, at the right end of its row.
        private func clickedSortLabel(row: Int, section: SidebarSection, in table: NSTableView) -> Bool {
            guard let event = NSApp.currentEvent, let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false),
                  let label = model.sortLabel(for: section) else { return false }
            let x = cell.convert(event.locationInWindow, from: nil).x
            return x >= cell.bounds.width - SidebarRowView.sortLabelWidth(label) - 12
        }

        /// How a section is sorted: notes by date edited, date created or title; folders and tags
        /// by name or date modified.
        private func sortMenu(for section: SidebarSection) -> NSMenu? {
            let menu = NSMenu()
            switch section {
            case .notes:
                for (title, isOn, choose) in model.sortChoices {
                    let entry = item(title) { choose($0) }
                    entry.state = isOn ? .on : .off
                    menu.addItem(entry)
                }
            case .folders, .tags, .pinned, .types, .properties, .values, .images, .linkedNote, .unplacedTopics, .otherNames, .property:
                return nil
            }
            return menu
        }

        /// Whether the click was on a folder's or tag's unfold arrow, before its icon: anywhere
        /// from a little before the arrow up to the icon, so it's easy to hit. Measured in the
        /// row's cell, which the source list style insets from the row.
        private func clickedArrow(row: Int, depth: Int, in table: NSTableView, at location: NSPoint? = nil) -> Bool {
            guard let location = location ?? (table as? SidebarTableView)?.pressLocation ?? NSApp.currentEvent?.locationInWindow,
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) else { return false }
            let x = cell.convert(location, from: nil).x
            return shownCellInputs?.hasArrows == true && x >= SidebarRowView.arrowStart(depth: depth) - 6 && x < SidebarRowView.placeStart(depth: depth)
        }

        /// The same for a tag's arrow, before its name.
        private func clickedArrow(ofTag row: Int, depth: Int, in table: NSTableView, at location: NSPoint? = nil) -> Bool {
            guard let location = location ?? (table as? SidebarTableView)?.pressLocation ?? NSApp.currentEvent?.locationInWindow,
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) else { return false }
            let x = cell.convert(location, from: nil).x
            return x >= SidebarRowView.topicArrowStart(depth: depth) - 6 && x < SidebarRowView.topicStart(depth: depth)
        }

        // MARK: Dragging notes onto folders

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            switch rows[row] {
            case .note(let id): return id as NSString
            case .topic(let name, let above):
                draggedTopic = (name, above.last)
                return Subject.tag(name).pageID as NSString
            case .foundTopic(let name, _):
                draggedTopic = (name, model.store.topicTree.parent(of: name))
                return Subject.tag(name).pageID as NSString
            case .place(.folder(let path), _, _): return (VaultModel.folderDragPrefix + path) as NSString
            case .place(.saved(let id), _, _): return (VaultModel.savedDragPrefix + id) as NSString
            case let row:
                guard isAtTop, let key = model.topKey(of: row) else { return nil }
                return (VaultModel.placeDragPrefix + key) as NSString
            }
        }

        /// Whether the list is the sidebar's top level, whole: what can be put in another order.
        private var isAtTop: Bool {
            rows.contains(.place(.inbox, depth: 0)) && rows.contains(.place(.trash, depth: 0))
        }

        /// The tag being dragged, and what it was under.
        private var draggedTopic: (name: String, from: String?)?

        /// The top-level row being dragged, by its key (see `topKey`).
        private var draggedKey: String?

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            draggedKey = isAtTop && rowIndexes.count == 1 ? rowIndexes.first.flatMap { rows.indices.contains($0) ? model.topKey(of: rows[$0]) : nil } : nil
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            draggedKey = nil
            draggedTopic = nil
            spring(open: nil)
        }

        /// Where a dragged tag would go.
        private enum TagDrop { case onto(String, row: Int), topLevel }

        /// A tag dropped on another goes in it. Dropped between two, it goes in what they're in
        /// (they're in order of name, so there's no place between them to choose), and at the
        /// top level or below the last, to the top level. Nil where it can't go, or is already.
        private func tagDrop(_ dragged: (name: String, from: String?), at row: Int, _ operation: NSTableView.DropOperation) -> TagDrop? {
            let tree = model.store.topicTree
            func onto(_ target: String, row: Int) -> TagDrop? {
                dragged.from != target && tree.canPut(dragged.name, in: target) ? .onto(target, row: row) : nil
            }
            if row >= 0, operation == .on {
                guard rows.indices.contains(row), case .topic(let target, _) = rows[row] else { return nil }
                return onto(target, row: row)
            }
            if rows.indices.contains(row), case .topic(_, let above) = rows[row], let parent = above.last {
                return rows[..<row].lastIndex(of: .topic(parent, above: Array(above.dropLast()))).flatMap { onto(parent, row: $0) }
            }
            // (Not among search results or those with no place, which aren't the tree.)
            if rows.indices.contains(row), case .foundTopic = rows[row] { return nil }
            return dragged.from != nil || !tree.contains(dragged.name) ? .topLevel : nil
        }

        /// The folded tag held over while dragging, which opens after a moment.
        private var springing: (row: SidebarRow, work: DispatchWorkItem)?

        private func spring(open row: SidebarRow?) {
            guard springing?.row != row else { return }
            springing?.work.cancel()
            springing = nil
            guard let row, case .topic(let name, let above) = row, topicUnfolds(name),
                  !parent.expanded.contains(VaultModel.expansionKey(topic: name, above: above)) else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, draggedTopic != nil else { return }
                parent.setExpanded(true, topic: name, above: above)
            }
            springing = (row, work)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }

        /// The drag has left the list.
        func dragLeft() { spring(open: nil) }

        /// The gap a dragged top-level row would go in: above another, or above Trash (last).
        /// Below an unfolded folder's own row is inside it, so not between places.
        private func isGapAtTop(_ row: Int) -> Bool {
            guard isAtTop, rows.indices.contains(row) else { return false }
            return rows[row] == .place(.trash, depth: 0) || model.topKey(of: rows[row]) != nil
        }

        /// Where a dragged saved filter can go: above another listed with it, or just below the
        /// last of them.
        private func savedDropRow(_ row: Int, dragging id: String) -> Int? {
            guard let dragged = model.store.savedFilter(id) else { return nil }
            let together = rows.indices.filter { index in
                guard case .place(.saved(let other), _, _) = rows[index] else { return false }
                return model.store.savedFilter(other)?.listedUnder == dragged.listedUnder
            }
            guard let last = together.last else { return nil }
            return together.contains(row) || row == last + 1 ? row : nil
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            // Only rows dragged within Point: text dragged in from another app isn't a note or
            // folder to move, even if it reads like one.
            guard info.draggingSource != nil else { return [] }
            let dragged = (info.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .string) }
            // A tag, onto the one it's to be part of.
            if dragged.contains(where: { Subject(pageID: $0) != nil }) {
                let isOver = operation == .on && rows.indices.contains(row)
                guard let draggedTopic, dragged.count == 1 else { return [] }
                if isOver, case .topic(let target, _) = rows[row], model.store.topicTree.canPut(draggedTopic.name, in: target) {
                    spring(open: rows[row])
                } else {
                    spring(open: nil)
                }
                switch tagDrop(draggedTopic, at: row, operation) {
                case .onto(_, let row): tableView.setDropRow(row, dropOperation: .on)
                case .topLevel: tableView.setDropRow(-1, dropOperation: .on) // The whole list lights up.
                case nil: return []
                }
                return .move
            }
            // Something at the top level, between the others there, to reorder them.
            if draggedKey != nil, operation == .above, isGapAtTop(row) { return .move }
            if dragged.contains(where: { $0.hasPrefix(VaultModel.placeDragPrefix) }) { return [] }
            if draggedKey != nil, dragged.contains(where: { $0.hasPrefix(VaultModel.savedDragPrefix) }) {
                // A filter goes in no folder: over a row, it's the gap above.
                guard isGapAtTop(row) else { return [] }
                tableView.setDropRow(row, dropOperation: .above)
                return .move
            }
            // A saved filter in a folder, between the others, to reorder them.
            if let first = dragged.first(where: { $0.hasPrefix(VaultModel.savedDragPrefix) }) {
                guard dragged.count == 1, let target = savedDropRow(row, dragging: String(first.dropFirst(VaultModel.savedDragPrefix.count))) else { return [] }
                tableView.setDropRow(target, dropOperation: .above)
                return .move
            }
            guard operation == .on, rows.indices.contains(row) else { return [] }
            switch rows[row] {
            case .place(.folder, _, _), .place(.allNotes, _, _): return .move
            // Notes out of their folder, and a folder out of the one it's in.
            case .place(.inbox, _, _): return dragged.contains { $0.hasPrefix(VaultModel.folderDragPrefix) } ? [] : .move
            case .place(.everything, _, _): return dragged.allSatisfy { $0.hasPrefix(VaultModel.folderDragPrefix) } ? .move : []
            // The heading over the folders: the top level.
            case .header(.folders) where model.place == .allNotes || parent.content == .places: return .move
            default: return []
            }
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            // Every row dragged: several notes picked go together.
            let dragged = (info.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .string) }
            guard info.draggingSource != nil, !dragged.isEmpty else { return false }
            if let topic = draggedTopic {
                switch tagDrop(topic, at: row, dropOperation) {
                case .onto(let target, _):
                    return model.store.changeTopics("Couldn’t move the tag", done: "Moved “\(topic.name)” into “\(target)”") { $0.put(topic.name, in: target) }
                case .topLevel:
                    return model.store.changeTopics("Couldn’t move the tag", done: "Moved “\(topic.name)” to the top level") { $0.put(topic.name, in: nil) }
                case nil: return false
                }
            }
            if let key = draggedKey, dropOperation == .above {
                guard isGapAtTop(row) else { return false }
                return moveAtTop(key, before: model.topKey(of: rows[row]))
            }
            if let first = dragged.first, first.hasPrefix(VaultModel.savedDragPrefix) {
                let id = String(first.dropFirst(VaultModel.savedDragPrefix.count))
                let under = model.store.savedFilter(id)?.listedUnder
                // Onto the row it's above, if that's one of those it's listed with.
                let target: String? = if rows.indices.contains(row), case .place(.saved(let other), _, _) = rows[row],
                                         model.store.savedFilter(other)?.listedUnder == under { other } else { nil }
                return model.store.changeSidebar("Couldn’t move the filter") { $0.move(id, before: target) }
            }
            let folder: String
            switch rows[row] {
            case .place(.folder(let path), _, _): folder = path
            case .place(.allNotes, _, _), .place(.inbox, _, _), .place(.everything, _, _), .header(.folders): folder = ""
            default: return false
            }
            for item in dragged { model.drop(item, onFolder: folder) }
            if dragged.count > 1 { model.listSelection = [] }
            return true
        }

        @discardableResult
        func moveAtTop(_ key: String, before target: String?) -> Bool {
            let shown = rows.compactMap(model.topKey(of:))
            return model.store.changeSidebar("Couldn’t move it") { $0.moveAtTop(key, before: target, shown: shown) }
        }

        // MARK: Right-click menus

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            switch rows[table.clickedRow] {
            case .trashed(let trashed):
                menu.addItem(item("Put Back") { $0.store.restore(trashed) })
                menu.addItem(item("Delete Now") { $0.store.deleteForever(trashed) })
            case .topic(let name, _), .foundTopic(let name, _):
                model.tagMenuItems(name).forEach(menu.addItem)
            case .note(let id) where model.listSelection.count > 1 && model.listSelection.contains(id):
                // One of several picked: for them all.
                let notes = model.actedOn
                let ids = notes.map(\.id)
                let readable = ids.filter(model.canMarkRead)
                if !readable.isEmpty {
                    menu.addItem(item(readable.contains(where: model.isUnread) ? "Mark as Read" : "Mark as Unread") { $0.toggleRead(ids) })
                }
                menu.addItem(item(ids.allSatisfy(model.isBookmarked) ? "Remove Bookmarks" : "Add Bookmarks") { $0.toggleBookmarks(ids) })
                menu.addItem(item("Move \(notes.count) Notes to Folder…") { $0.moving = .init(notes) })
                menu.addItem(.separator())
                menu.addItem(item("Move \(notes.count) Notes to Trash") { $0.moveToTrash(notes) })
            case .note(let id):
                guard let note = model.notes.first(where: { $0.id == id }) else { return }
                menu.addItem(item("Open in New Tab") { $0.newTab(noteID: note.id) })
                menu.addItem(item("Open to the Side") { $0.openToTheSide(note.id) })
                menu.addItem(.separator())
                if model.canMarkRead(id) {
                    menu.addItem(item(model.isUnread(id) ? "Mark as Read" : "Mark as Unread") { $0.toggleRead(id) })
                }
                menu.addItem(item(model.isBookmarked(id) ? "Remove Bookmark" : "Add Bookmark") { $0.toggleBookmark(id) })
                menu.addItem(item("Rename…") { $0.renaming = note })
                menu.addItem(item("Move to Folder…") { $0.moving = .init([note]) })
                menu.addItem(item("Add Tag…") { $0.tagging = note })
                menu.addItem(item("Show in Finder") { $0.showInFinder(note) })
                menu.addItem(.separator())
                menu.addItem(item("Move to Trash") { $0.moveToTrash(note) })
            case .place(.saved(let id), _, _):
                guard let saved = model.store.savedFilter(id) else { return }
                menu.addItem(item("Rename…") { $0.editingSidebar = .filter(id) })
                if let folder = saved.folder {
                    menu.addItem(item(saved.atTop == true ? "List in “\(FolderTree.name(of: folder))”" : "List at Top of Sidebar") {
                        $0.store.changeSidebar("Couldn’t move the filter") { settings in
                            guard let index = settings.filters.firstIndex(where: { $0.id == id }) else { return }
                            settings.filters[index].atTop = saved.atTop == true ? nil : true
                        }
                    })
                }
                menu.addItem(.separator())
                menu.addItem(item("Remove Filter…") { $0.removeSavedFilter(id) })
            case .place(let place, _, _):
                if place != .allNotes, place != .inbox, place != .everything, place != .trash {
                    menu.addItem(item(model.isPinned(place) ? "Unpin" : "Pin to Sidebar") { $0.togglePin(place) })
                }
                // Renamed in every note that has it.
                let rename: VaultStore.VaultRename? = switch place {
                case .tag(let tag): .tag(tag)
                case .property(let name): .property(name)
                case .propertyValue(let name, let value): .value(property: name, value: value)
                default: nil
                }
                // A list note of the notes here, named after the place.
                switch place {
                case .folder(let path) where !path.isEmpty:
                    menu.addItem(item("New List of These Notes") { $0.createList(of: place) })
                case .tag, .kind, .propertyValue:
                    menu.addItem(item("New List of These Notes") { $0.createList(of: place) })
                default: break
                }
                if let rename {
                    let title = switch rename {
                    case .tag: "Rename Tag…"
                    case .property: "Rename Property…"
                    case .value: "Change Value…"
                    }
                    menu.addItem(item(title) { $0.renamingAcrossVault = rename })
                }
                let path: String? = switch place {
                case .folder(let path): path
                case .allNotes: ""
                default: nil
                }
                // How far back its notes go before they fold away.
                if let path = place == .everything ? "" : path, place != .allNotes {
                    let older = NSMenu()
                    let current = model.store.sidebar.folders[path]?.older
                    for (title, value) in SidebarSettings.FolderLook.olderChoices {
                        let entry = item(title.capitalized) { $0.store.changeSidebar("Couldn’t change the folder") { $0.setLook(of: path) { $0.older = value } } }
                        entry.state = current == value ? .on : .off
                        older.addItem(entry)
                    }
                    let entry = NSMenuItem(title: "Fold Older Notes", action: nil, keyEquivalent: "")
                    entry.submenu = older
                    menu.addItem(entry)
                }
                // What a plain new note here starts from.
                if let path, model.store.canHaveTemplate(path) {
                    let templates = model.store.sidebar.templateChoices(of: path, among: model.store.templates.map(\.name))
                    let submenu = NSMenu()
                    for (title, value) in templates.choices {
                        let entry = item(title) { $0.store.setTemplate(value, ofFolder: path) }
                        entry.state = templates.current == value ? .on : .off
                        submenu.addItem(entry)
                    }
                    let entry = NSMenuItem(title: "New Notes Start From", action: nil, keyEquivalent: "")
                    entry.submenu = submenu
                    menu.addItem(entry)
                }
                if place == .inbox || place == .everything || path?.isEmpty == false {
                    menu.addItem(item("Change Icon…") { $0.editingSidebar = .icon(place) })
                }
                if let path, let root = model.root {
                    if !path.isEmpty { menu.addItem(item("Rename Folder…") { $0.renamingFolder = .init(path: path) }) }
                    menu.addItem(item("New Folder Inside…") { $0.newFolder(in: path) })
                    menu.addItem(item("Show in Finder") { _ in
                        NSWorkspace.shared.activateFileViewerSelecting([path.isEmpty ? root : root.appendingPathComponent(path)])
                    })
                }
            default:
                break
            }
        }

        private func item(_ title: String, _ action: @escaping (VaultModel) -> Void) -> NSMenuItem {
            let item = ClosureMenuItem(title: title) { [weak self] in
                guard let model = self?.model else { return }
                action(model)
            }
            return item
        }
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("Not used") }

    @objc private func run() { handler() }
}

/// Shows a SwiftUI view but lets every click through to the table underneath, so the table
/// handles selection, right-click menus and dragging. (A plain hosting view keeps right-clicks
/// for itself, which stopped the table's menu appearing.)
/// The note list's table. Return or Tab moves the keyboard into the open note.
final class SidebarTableView: NSTableView {
    /// The sidebar's tree: its selection is blue only while it has the keyboard, as
    /// the last thing picked (the note list's is blue whenever the window's in front).
    var emphasizesOnlyWithKeyboard = false

    /// How far in from each side the source list style puts its cells.
    static let rowInset: CGFloat = 16

    /// The height of a heading held at its top, if one is: a row scrolled to isn't left under it.
    var heldRoom: CGFloat = 0

    override func scrollRowToVisible(_ row: Int) {
        super.scrollRowToVisible(row)
        guard heldRoom > 0, row >= 0, row < numberOfRows, let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView, inset = scrollView.contentInsets.top
        let top = max(rect(ofRow: row).minY - heldRoom, 0) - inset
        guard clip.bounds.minY > top + 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Called when its width changes.
    var onWidthChange: (() -> Void)?

    /// Called for → (true) and ← (false), with the row selected; true if it was used.
    var onUnfoldKey: ((Bool) -> Bool)?

    /// The notes selected in it (not folders or tags), for Move to Trash's ⌘⌫.
    var selectedNoteIDs: (() -> [Note.ID])?

    /// Called when something dragged over it leaves.
    var onDragLeft: (() -> Void)?

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        onDragLeft?()
    }

    /// Where the mouse button went down, in the window, while it's held (the table tracks the
    /// press until it comes up): what a click picks is judged from this, not from the event
    /// of the moment, which mid-press can be another kind (a trackpad's pressure).
    private(set) var pressLocation: NSPoint?

    override func mouseDown(with event: NSEvent) {
        pressLocation = event.locationInWindow
        defer { pressLocation = nil }
        super.mouseDown(with: event)
    }

    /// Its one column always as wide as it is. (Columns only follow a table that resizes, from
    /// the width they start at: in the narrow tree, the rows were drawn in
    /// a column narrower than the table, their names cut to a letter.)
    override func layout() {
        super.layout()
        if let column = tableColumns.first, abs(column.width - bounds.width) > 0.5 { sizeLastColumnToFit() }
        onWidthChange?()
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty, event.keyCode == 36 || event.keyCode == 48 || event.keyCode == 76, // Return, Tab, Enter
           let editor = window.flatMap({ Self.firstTextView(in: $0.contentView) }) {
            window?.makeFirstResponder(editor)
            return
        }
        // → unfolds the selected folder or tag, ← folds it (⌥, all inside it too).
        if modifiers.subtracting(.option).isEmpty, event.keyCode == 124 || event.keyCode == 123,
           onUnfoldKey?(event.keyCode == 124) == true {
            return
        }
        super.keyDown(with: event)
    }

    /// The first note editor in the window (the main one, left of any side note).
    private static func firstTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? MarkdownTextView { return textView }
        for subview in view.subviews {
            if let found = firstTextView(in: subview) { return found }
        }
        return nil
    }
}

/// A sidebar row. Its selection is blue whenever the window is in front, unless another list
/// (the sidebar's tree) has the keyboard: the note open is the thing picked, whether
/// the keyboard is in the list or in the note. (A table's own rule, blue only while it has
/// the keyboard, made the open note grey as soon as it was being edited.)
final class SidebarTableRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { shouldEmphasize }
        // AppKit's own idea (blue only while the list has the keyboard) is set aside for ours.
        set {
            syncEmphasis()
            refreshCells()
        }
    }

    private var shouldEmphasize: Bool {
        guard let window, window.isKeyWindow else { return false }
        if (superview as? SidebarTableView)?.emphasizesOnlyWithKeyboard == true { return window.firstResponder === superview }
        if let list = window.firstResponder as? NSTableView, list !== superview { return false }
        return true
    }

    /// The selection's glass is blue or grey by the value last set, not by the getter: kept
    /// in step, or a selected note could show white text on a grey highlight when the
    /// keyboard moved (to the note, say) with nothing set.
    private func syncEmphasis() {
        let emphasized = shouldEmphasize
        if super.isEmphasized != emphasized { super.isEmphasized = emphasized }
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        isSelected && isEmphasized ? .emphasized : .normal
    }

    override var isSelected: Bool {
        didSet { refreshEmphasis() }
    }

    /// Just before drawing, the cells take the highlight about to be drawn. Whether it's blue
    /// is worked out as it's drawn (from the window and where the keyboard is), and nothing
    /// tells the row when that changes in every case: a note's row could
    /// be drawn blue with its text still black, as for a grey highlight.
    override func viewWillDraw() {
        syncEmphasis()
        refreshCells()
        super.viewWillDraw()
    }

    private func refreshCells() {
        for case let cell as HostingCell in subviews { cell.matchRow() }
    }

    /// A cell put in the row (new, or reused from another) takes the row's highlight.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? HostingCell)?.matchRow()
    }

    /// Redraws the highlight and tells the cells, after focus moves or the window changes.
    func refreshEmphasis() {
        syncEmphasis()
        needsDisplay = true
        refreshCells()
    }
}

final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A table cell showing a SwiftUI view.
final class HostingCell: NSTableCellView {
    private var hosting: PassthroughHostingView<SidebarRowView>?
    private var view: SidebarRowView?

    /// Whether the view was last shown on the blue highlight.
    private var shownEmphasized = false

    /// Emphasized when its row is selected on the blue highlight. Worked out from the row
    /// itself, not from the style AppKit hands the cell, which can be the table's own idea
    /// (blue only while the list has the keyboard): a selected note could be drawn blue with
    /// its text still black.
    private var isEmphasized: Bool {
        guard let row = superview as? SidebarTableRowView else { return backgroundStyle == .emphasized }
        return row.isSelected && row.isEmphasized
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { matchRow() }
    }

    /// Redraws the view if its row's highlight has changed since it was shown.
    func matchRow() {
        guard let view, isEmphasized != shownEmphasized else { return }
        show(view)
    }

    func show(_ view: SidebarRowView, sliding: Bool = false) {
        self.view = view
        var view = view
        view.isEmphasized = isEmphasized
        shownEmphasized = view.isEmphasized
        if let hosting {
            if sliding, !Motion.isReduced {
                withAnimation(.easeInOut(duration: 0.25)) { hosting.rootView = view }
            } else {
                hosting.rootView = view
            }
        } else {
            let hosting = PassthroughHostingView(rootView: view)
            // Fill the row, whatever its height: without this the hosting view pins itself to
            // the height its content had when first made, so a row that later grows (when its
            // tags arrive) keeps a one-line view and the tags line is cut off.
            hosting.sizingOptions = []
            hosting.translatesAutoresizingMaskIntoConstraints = false
            addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
                hosting.topAnchor.constraint(equalTo: topAnchor),
                hosting.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            self.hosting = hosting
        }
    }
}

/// What one sidebar row looks like.
struct SidebarRowView: View {
    let row: SidebarRow
    /// Observed, so a row redraws when tags or dates change. (Handing the cell a new view
    /// with the same plain reference wouldn't: SwiftUI sees nothing different and skips it.)
    @ObservedObject var model: VaultModel
    let collapsed: Set<SidebarSection>
    /// Folders unfolded to show their subfolders.
    var expanded: Set<String> = []
    /// Whether any place in the list has an arrow: if none has, they don't leave room for one.
    var hasArrows = false
    /// Notes' titles on as many lines as they take.
    var wrapsTitles = false
    /// How wide the row is, which a wrapped title's lines are broken to fit, exactly as its
    /// height was measured (so a title never wraps onto more lines than its row has room for).
    var rowWidth: CGFloat?
    /// Selected, on the blue highlight: text and icons go white.
    var isEmphasized = false
    /// For a date's label after another group's notes: a line above it.
    var dividesAbove = false
    /// Whether the list is by day, under months.
    var showsDays = false
    /// Whether people are under their letters.
    var showsLetters = false
    /// A note with a ribbon at its end, being bookmarked.
    var isMarkedBookmarked = false
    /// A heading just below the band behind a folder's bookmarks.
    var isAfterBand = false
    private var holdsHeadings: Bool { showsDays || showsLetters }
    /// Where a tag's arrow is: each level's under the name of what it's in.
    static func topicArrowStart(depth: Int) -> CGFloat { 2 + CGFloat(depth) * 14 }
    /// Where a tag's name starts, after the room for its arrow, so names in one tag line up.
    static func topicStart(depth: Int) -> CGFloat { topicArrowStart(depth: depth) + arrowWidth + 4 }
    static func topicHeight(depth: Int, density: VaultModel.SidebarDensity) -> CGFloat {
        if let row = LightLook.now.noteRow { return CGFloat(row) - (depth == 0 ? 0 : 1) }
        if LightLook.now.isOneShape, density == .comfortable { return depth == 0 ? 28 : 27 }
        return density == .compact ? (depth == 0 ? 27 : 23) : depth == 0 ? 32 : depth == 1 ? 27 : 25
    }
    /// Where a folder's or tag's unfold arrow is, indented by depth: under its parent's icon,
    /// as in Finder. Every place's row leaves room for one, so icons line up, unless none has one.
    static func arrowStart(depth: Int) -> CGFloat { 2 + CGFloat(depth) * (arrowWidth + arrowGap) }
    /// Where a folder's or tag's icon starts, after the room for its arrow.
    static func placeStart(depth: Int) -> CGFloat { arrowStart(depth: depth) + arrowWidth + arrowGap }
    /// Where the icons start in a list with no arrows.
    static let plainStart: CGFloat = 4
    static let iconWidth: CGFloat = 16
    static let arrowWidth: CGFloat = 12
    static let arrowGap: CGFloat = 0

    /// Whether a place unfolds from its arrow: a folder with folders in it, or a tag with tags
    /// under it, in a tree (in a list of places, the top of the sidebar or pins, its
    /// subfolders have nowhere to show). Not the vault itself, at the top of the tree: its
    /// folders are the tree.
    static func unfolds(_ place: SidebarPlace, inTree: Bool, model: VaultModel) -> Bool {
        inTree && place.unfolds && !model.subplaces(of: place).isEmpty
    }

    static func name(of place: SidebarPlace, depth: Int) -> String { depth > 0 ? place.shortName : place.title }

    /// A row's name: the vault's own, for the top of the sidebar's tree.
    /// The templates and attachments folders by their job, whatever the folders are called.
    private func name(of place: SidebarPlace, depth: Int) -> String {
        if place == .allNotes { return model.root?.lastPathComponent ?? "Vault" }
        return depth > 0 && place.isTag ? place.shortName : model.title(for: place)
    }

    /// The width of a section's sort label and its arrows.
    static func sortLabelWidth(_ label: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        return ceil((label as NSString).size(withAttributes: [.font: font]).width) + 2 + 8
    }

    var body: some View {
        // Dark's colours are white and light grey, as on the system's blue highlight.
        Group {
            if isEmphasized {
                content.environment(\.colorScheme, .dark)
            } else {
                content
            }
        }
        .offset(y: -raise)
    }

    /// A row of words alone sits as high in its highlight as a tab's title does in its tab:
    /// centred by the line's own box, it reads low. One with an icon or an arrow stays in the
    /// middle: a shape off centre shows more than words do, and the words belong level with it.
    private var raise: CGFloat {
        guard LightLook.now.isOneShape else { return 0 }
        switch row {
        case .note, .person, .trashed: return PaneTab.titleRaise
        default: return 0
        }
    }

    /// A tag's row: an arrow if there are others in it, its name (and the other name it was
    /// found by), and how many notes it has. The count always shows: a long name's cut short.
    private func topicRow(_ name: String, also: String? = nil, depth: Int, isOpen: Bool?, count: Int, start: CGFloat? = nil) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: NSFont.systemFontSize, weight: depth == 0 ? .semibold : .regular))
                .foregroundStyle(depth > 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .layoutPriority(1)
            if let also { Text("also \(also)").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 0)
            Text(count.formatted()).font(.caption).foregroundStyle(.tertiary).monospacedDigit().fixedSize().layoutPriority(2)
        }
        .padding(.leading, start ?? Self.topicStart(depth: depth))
        .overlay(alignment: .leading) {
            if let isOpen {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: Self.arrowWidth)
                    .padding(.leading, Self.topicArrowStart(depth: depth))
            }
        }
        .padding(.trailing, 8)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        switch row {
        case .header(.unplacedTopics):
            // At the foot of the tags, apart from them.
            VStack(spacing: 0) {
                Divider().padding(.horizontal, 8).padding(.top, 6)
                topicRow(SidebarSection.unplacedTopics.title, depth: 0, isOpen: !collapsed.contains(.unplacedTopics), count: model.store.unplacedTopics.count)
            }
        case .header(let section):
            let isOpen = !collapsed.contains(section)
            HStack(spacing: 4) {
                Text(section.title)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                Spacer(minLength: 4)
                if let label = model.sortLabel(for: section) {
                    // Drawn only: the table takes the click and shows the menu.
                    HStack(spacing: 2) {
                        Text(label)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    // On one line, however narrow the column: the label is cut short instead.
                    .fixedSize()
                    .help("How \(section.title.lowercased()) are sorted")
                }
            }
            // Subheadline (11 points), as Finder's sidebar labels.
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 8)
            // The arrows' right edge on the counts' (the symbol has a little room at its side).
            .padding(.trailing, 7.5)
            // As much room below the label as above it, down to the line when it's folded.
            .padding(.bottom, 5)
            .help(isOpen ? "Hide \(section.title.lowercased())" : "Show \(section.title.lowercased())")
        case .dateGroup(let label, _):
            DateGroupLabel(label: label, isMonth: holdsHeadings)
                // A month is midway down the room under its line, exactly as it is when held at
                // the top, so it doesn't move as it gets there.
                .padding(.top, holdsHeadings && dividesAbove ? SidebarTable.Coordinator.groupLineRoom : 0)
                // A line at the top, parting this group from the one before, a little below
                // the last note so it doesn't crowd it.
                .overlay(alignment: .top) {
                    if isAfterBand {
                        // The foot of the band is its line.
                    } else if dividesAbove, holdsHeadings {
                        MonthLine().padding(.horizontal, -SidebarTableView.rowInset)
                    } else if dividesAbove {
                        Divider()
                            .padding(.horizontal, 8)
                            .padding(.top, SidebarTable.Coordinator.groupLineRoom - 1)
                    }
                }
        case .dayBreak:
            Color.clear
        case .older(let count, let shown):
            Label(shown ? "Hide older" : "Show \(count.formatted()) older", systemImage: "clock")
                .lineLimit(1)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
        case .count(let label):
            Text(label)
                .lineLimit(1)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
        case .divider:
            // Low in its row: the room above ends the section before it, which otherwise
            // looks cramped (most of all a collapsed section, its heading right on the line).
            Divider()
                .padding(.horizontal, 8)
                .padding(.bottom, 5)
                .frame(maxHeight: .infinity, alignment: .bottom)
        case .place(let place, let depth, let inTree):
            HStack(spacing: 6) {
                // The unfold arrow, before the icon (drawn only: the table takes the click).
                // Its room is kept on rows with no arrow, so their icons line up.
                Color.clear
                    .frame(width: hasArrows ? Self.arrowWidth : 0)
                    .overlay {
                        if hasArrows, Self.unfolds(place, inTree: inTree, model: model) {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(expanded.contains(VaultModel.expansionKey(place)) ? 90 : 0))
                        }
                    }
                .padding(.trailing, Self.arrowGap - 6)
                Image(systemName: model.symbol(for: place))
                    // White on the selection's blue (the tree's); otherwise blue, as in Finder.
                    .foregroundStyle(isEmphasized ? AnyShapeStyle(.primary)
                                     : place.isTag || place.isPropertyValue || !LightLook.now.colorsPlaceIcons ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                    .frame(width: Self.iconWidth)
                NameAndCount(name: name(of: place, depth: depth), count: place == .allNotes || !LightLook.now.showsPlaceCounts ? nil : "\(model.store.sidebarCount(of: place))")
            }
            .padding(.leading, hasArrows ? Self.arrowStart(depth: depth) : Self.plainStart)
            .padding(.trailing, 8)
            .frame(maxHeight: .infinity)
        case .topic(let name, let above):
            topicRow(name, depth: above.count, isOpen: model.store.topicTree.children(of: name).isEmpty ? nil : expanded.contains(VaultModel.expansionKey(topic: name, above: above)),
                     count: model.store.topicCounts[name.lowercased()] ?? 0)
                .help((above + [name]).joined(separator: " › "))
        case .foundTopic(let name, let also):
            // Away from its place: what it's part of is beneath it. Found, they're a plain list;
            // those with no place step in under their heading.
            let path = model.store.topicTree.path(to: name), start = model.isFiltering ? 8 : Self.topicStart(depth: 1)
            VStack(alignment: .leading, spacing: 0) {
                topicRow(name, also: also, depth: 1, isOpen: nil, count: model.store.topicCounts[name.lowercased()] ?? 0, start: start)
                    .fixedSize(horizontal: false, vertical: true)
                if !path.isEmpty {
                    Text(path.joined(separator: " › ")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).padding(.leading, start).padding(.trailing, 8)
                }
            }
            .frame(maxHeight: .infinity)
        case .person(let name):
            NameAndCount(name: name, count: (model.store.vaultPeople.person(named: name)?.count ?? 0).formatted(),
                         // Sorted by it, their surname stands out.
                         heavy: model.store.peopleSort == .surname ? model.store.peopleIndex.surnames[name] : nil)
                // In from their letter, as notes are from their month.
                .padding(.leading, showsLetters ? 12 : 0)
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity)
        case .note(let id):
            // By its ID, not by going through every note (rows are drawn again and again).
            if let note = model.store.notesByID[id] {
                SidebarNoteRow(note: note, model: model, wrapsTitle: wrapsTitles, rowWidth: rowWidth, isEmphasized: isEmphasized, showsDays: showsDays,
                               isMarkedBookmarked: isMarkedBookmarked)
            }
        case .image(let path):
            if let image = model.store.image(path) {
                SidebarImageRow(image: image)
            }
        case .trashed(let trashed):
            HStack(spacing: 6) {
                Text(trashed.title)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(trashed.deleted, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
            .help("Right-click to put it back, or delete it now")
        }
    }
}

/// A place's or topic's name, and how many notes it has at the end of its row; in a sidebar too
/// narrow for both, the name alone, with the count's room.
private struct NameAndCount: View {
    let name: String
    let count: String?
    /// The part of the name in heavier type.
    var heavy: String?

    private var title: AttributedString {
        var title = AttributedString(name)
        if let heavy, let range = title.range(of: heavy, options: .backwards) { title[range].font = .body.weight(.medium) }
        return title
    }

    var body: some View {
        let title = title
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                if let count {
                    Text(count)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            Text(title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A note in the sidebar: its name, and optionally its date and tags. Its kind can mark it
/// unread (a dot before it) and put some of its properties under its name.
struct SidebarNoteRow: View {
    /// The line under a note's title: its kind's detail and tags; or, found by the words typed
    /// being in its text, the part of it they're in. Watches the filter itself, so only this
    /// line is drawn again as more is typed.
    private struct SecondLine: View {
        let id: Note.ID
        let title: String
        /// The day it's listed by, if that isn't said in its title or heading.
        let day: Date?
        @ObservedObject var model: VaultModel
        @ObservedObject var filterTools: FilterToolsState
        let isEmphasized: Bool
        @State private var found: (asked: String, snippet: String?)?

        var body: some View {
            let words = model.filterText.words
            let isMention = !words.isEmpty && model.showsMentions(id)
            let asked = isMention ? "\(id)|\(words)|\(model.store.indexGeneration)" : ""
            Group {
                // The last words' line stands until the new one comes.
                if isMention, let found, found.asked.hasPrefix(id + "|"), let snippet = found.snippet {
                    Text(marked(snippet))
                } else if let line = model.listSecondLine(for: id, day: day) {
                    Text(line)
                } else if isMention {
                    Text(" ") // Its room, until it's known.
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .task(id: asked) {
                guard isMention, found?.asked != asked, let index = model.store.index, case .text(let text)? = model.filterText.text else { return }
                let snippet = try? await index.snippet(of: text, in: id)
                guard !Task.isCancelled else { return }
                found = (asked, snippet)
            }
        }

        /// The words found stand out from the rest.
        private func marked(_ snippet: String) -> AttributedString {
            var line = AttributedString(), run = "", isMatch = false
            func end() {
                var part = AttributedString(run)
                if isMatch {
                    part.font = .subheadline.weight(.semibold)
                    part.foregroundColor = isEmphasized ? .white : .primary
                }
                line += part
                run = ""
            }
            for character in snippet {
                if character == SearchResult.matchStart || character == SearchResult.matchEnd {
                    end()
                    isMatch = character == SearchResult.matchStart
                } else {
                    run.append(character)
                }
            }
            end()
            return line
        }
    }

    let note: Note
    @ObservedObject var model: VaultModel
    /// On as many lines as it takes, rather than cut short.
    var wrapsTitle = false
    /// The row's width, which a wrapped title's lines are broken to fit.
    var rowWidth: CGFloat?
    /// Selected, on the blue highlight: the unread dot goes white.
    var isEmphasized = false
    /// Whether the list is by day, under months.
    var showsDays = false
    /// With a ribbon at its end.
    var isMarkedBookmarked = false

    /// Between a wrapped title's lines: the system's own spacing was too tight to read.
    static let wrappedLineSpacing: CGFloat = 3
    private static let padding: CGFloat = 8
    private static let spacing: CGFloat = 6
    private static let iCloudWidth: CGFloat = 16
    private static let unreadDot: CGFloat = 6
    /// Down to the middle of the title's first line.
    private static var unreadDotTop: CGFloat {
        let font = NSFont.preferredFont(forTextStyle: .body)
        return ((font.ascender - font.descender + font.leading) - unreadDot) / 2
    }

    private var showsDate: Bool {
        // In groups, the heading over it gives the date (unless sorted by title).
        model.listDateStyle == .beside || (model.listDateStyle == .groups && !showsDays && model.sort == .title && model.place != .recent)
    }

    /// Notes stand in from their date headings; and wherever a note may be unread, so its dot
    /// has room in the margin (in Recent, say, or sorted by title).
    private var indent: CGFloat {
        showsDays || model.store.tracksReading ? 12 : 0
    }

    /// A list note is marked: with "List" at the row's right where that's free (under date
    /// headings, or with dates off), else with a symbol before its title.
    private var isList: Bool { model.store.listNoteIDs.contains(note.id) }
    private var listMark: ListMark? { isList ? (showsDate ? .symbol : .label) : nil }
    enum ListMark { case symbol, label }
    private static let listSymbolWidth: CGFloat = 14
    /// How far "List" is raised from the title's baseline, to centre it on the title: half
    /// the difference between their capitals' heights.
    @MainActor private static var listLabelLift: CGFloat = {
        let title = NSFont.preferredFont(forTextStyle: .body), label = NSFont.preferredFont(forTextStyle: .caption1)
        return ((title.capHeight - label.capHeight) / 2).rounded()
    }()
    @MainActor private static var listLabelWidth: CGFloat = {
        let font = NSFont.preferredFont(forTextStyle: .caption1)
        return ceil(("List" as NSString).size(withAttributes: [.font: font]).width) + listLabelPadding * 2
    }()
    /// The room each side of "List", inside its shading.
    private static let listLabelPadding: CGFloat = 7

    /// Each date label's width, measured once (the same dates come up again and again).
    @MainActor private static var dateWidths: [String: CGFloat] = [:]

    /// The room a row `rowWidth` wide leaves its title.
    @MainActor static func titleWidth(of note: Note, model: VaultModel, showsDays: Bool, isMarkedBookmarked: Bool, rowWidth: CGFloat) -> CGFloat {
        let row = SidebarNoteRow(note: note, model: model, showsDays: showsDays)
        var width = rowWidth - padding * 2 - row.indent
        if !note.isDownloaded { width -= iCloudWidth + spacing }
        if isMarkedBookmarked { width -= BookmarkRibbon.width + spacing }
        switch row.listMark {
        case .symbol: width -= listSymbolWidth + spacing
        case .label: width -= listLabelWidth + spacing
        case nil: break
        }
        if row.showsDate {
            let label = row.dateLabel
            let labelWidth = dateWidths[label] ?? {
                let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
                let measured = ceil((label as NSString).size(withAttributes: [.font: font]).width)
                dateWidths[label] = measured
                return measured
            }()
            width -= labelWidth + spacing
        }
        // The spacer's least, and the gap before it (left out before, which squeezed a date
        // at the right onto two lines).
        width -= 4 + spacing
        return max(width, 20)
    }

    private var dateLabel: String { Self.label(for: model.listDate == .edited ? note.modified : note.created) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
                if listMark == .symbol {
                    Image(systemName: "list.bullet")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: Self.listSymbolWidth)
                        .help("A list")
                }
                Text(note.title)
                    .lineLimit(wrapsTitle ? nil : 1)
                    .lineSpacing(wrapsTitle ? Self.wrappedLineSpacing : 0)
                    .fixedSize(horizontal: false, vertical: wrapsTitle)
                    // Broken at the width the row's height was measured for.
                    .frame(width: wrapsTitle ? rowWidth.map { Self.titleWidth(of: note, model: model, showsDays: showsDays, isMarkedBookmarked: isMarkedBookmarked, rowWidth: $0) } : nil, alignment: .leading)
                Spacer(minLength: 4)
                if !note.isDownloaded {
                    Image(systemName: "icloud.and.arrow.down")
                        .foregroundStyle(.secondary)
                        .frame(width: Self.iCloudWidth)
                        .help("In iCloud, not yet downloaded")
                }
                if listMark == .label {
                    Text("List")
                        .font(.caption)
                        .fixedSize()
                        // On the selected row's blue: white, on a lighter shade, to stand out.
                        .foregroundStyle(isEmphasized ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                        .padding(.horizontal, Self.listLabelPadding)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isEmphasized ? Color.white.opacity(0.25) : Color.primary.opacity(0.07))
                            // The shape's in the row's middle; only the words are raised.
                            .offset(y: LightLook.now.isOneShape ? PaneTab.titleRaise : 0))
                        // Centred on the title's capitals, not sharing its baseline: on the
                        // baseline, the smaller text and its shading sat low.
                        .alignmentGuide(.firstTextBaseline) { [lift = Self.listLabelLift] in $0[.firstTextBaseline] + lift }
                        .help("A list")
                }
                // Before the date, so the dates stay lined up.
                if isMarkedBookmarked {
                    BookmarkRibbon(isEmphasized: isEmphasized)
                        .help("Bookmarked")
                        .accessibilityLabel("Bookmarked")
                }
                if showsDate {
                    Text(dateLabel)
                        .font(.caption)
                        .fixedSize()
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            SecondLine(id: note.id, title: note.title, day: showsDays ? model.dayUnderTitle(note) : nil, model: model, filterTools: model.filterTools, isEmphasized: isEmphasized)
        }
        // Unread, as Mail marks it: a dot in the margin, so titles stay lined up.
        .overlay(alignment: .topLeading) {
            if model.listLook(for: note.id)?.isUnread == true {
                Circle()
                    .fill(isEmphasized ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.accentColor))
                    .frame(width: Self.unreadDot, height: Self.unreadDot)
                    // In the middle of the margin before the title.
                    .offset(x: -(Self.padding + indent + Self.unreadDot) / 2, y: Self.unreadDotTop)
                    .accessibilityLabel("Unread")
            }
        }
        .padding(.horizontal, Self.padding)
        // Under date headings, indented, so the headings stand out.
        .padding(.leading, indent)
        .frame(maxHeight: .infinity, alignment: .center)
        .help(note.id)
    }

    /// Today's notes show the time, this week's the weekday, older ones the date.
    static func label(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

extension VaultModel {
    /// The name of how a section is sorted, shown at the right of its label: the notes only.
    /// (Folders and tags are sorted from the View menu and Settings, not the sidebar.)
    func sortLabel(for section: SidebarSection) -> String? {
        switch section {
        case .notes:
            if sortsByDay { return "Day" }
            return switch sort {
            case .modified: "Date edited"
            case .created: "Date created"
            case .title: "Title"
            }
        case .folders, .tags, .pinned, .types, .properties, .values, .images, .linkedNote, .unplacedTopics, .otherNames, .property:
            return nil
        }
    }
}

extension SidebarSettings {
    /// The icon chosen for a place, if one has been: a folder, All notes, or Inbox (which is
    /// also the top level).
    func icon(of place: SidebarPlace) -> String? {
        switch place {
        case .folder(let path): folders[path]?.icon
        case .everything: folders[""]?.icon
        case .inbox, .allNotes: inboxIcon
        default: nil
        }
    }

    mutating func setIcon(_ icon: String?, of place: SidebarPlace) {
        switch place {
        case .folder(let path): setLook(of: path) { $0.icon = icon }
        case .everything: setLook(of: "") { $0.icon = icon }
        case .inbox, .allNotes: inboxIcon = icon
        default: break
        }
    }
}

extension SidebarPlace {
    /// The sidebar's symbol for a place.
    var symbol: String {
        switch self {
        case .allNotes: "tray"
        case .folder: "folder"
        case .tag: "tag"
        case .everything: "tray.full"
        case .bookmarks: "bookmark"
        case .trash: "trash"
        case .properties: "list.bullet.rectangle"
        case .property: "text.alignleft"
        case .propertyValue: "equal"
        case .types: "square.grid.2x2"
        case .tags: "tag"
        case .kind: "doc.text"
        case .lists: "list.bullet.rectangle.portrait"
        case .recent: "clock"
        case .saved: "text.page.badge.magnifyingglass"
        case .inbox: "tray"
        }
    }
}

extension VaultModel {
    /// A place's name as shown: the templates and attachments folders by their job, whatever
    /// the folders are called.
    func title(for place: SidebarPlace) -> String {
        if case .folder(let path) = place, let special = store.specialFolder(at: path) { return special.title }
        if case .saved(let id) = place { return store.savedFilter(id)?.name ?? "Filter" }
        return place.title
    }

    /// A place's symbol: a property's says its type, as in the properties strip.
    func symbol(for place: SidebarPlace) -> String {
        switch place {
        case .folder, .everything, .inbox, .allNotes: store.sidebar.icon(of: place) ?? usualSymbol(for: place)
        default: usualSymbol(for: place)
        }
    }

    /// Its symbol unless another's been chosen for it.
    func usualSymbol(for place: SidebarPlace) -> String {
        switch place {
        case .folder(let path) where store.specialFolder(at: path) != nil: store.specialFolder(at: path)!.symbol
        case .property(let name): store.propertyTypes.type(forKey: name)?.symbol ?? guessedSymbol(name)
        case .kind(_, let name): store.kinds.kind(named: name)?.shownSymbol ?? place.symbol
        default: place.symbol
        }
    }

    /// For a property with no type set: from how its values read.
    private func guessedSymbol(_ name: String) -> String {
        store.guessedType(ofProperty: name).symbol
    }
}

private extension NSRange {
    /// The rows a range covers, as indexes.
    var toIndexSet: IndexSet { location == NSNotFound ? [] : IndexSet(integersIn: location..<(location + length)) }
}

/// An image in the sidebar: a small picture of it, and its name.
struct SidebarImageRow: View {
    let image: VaultImage
    @State private var thumbnail: CGImage?

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            Text(image.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .task(id: image.url) {
            guard image.isDownloaded else { return }
            thumbnail = await withCheckedContinuation { done in
                EditorImages.shared.picture(of: image.url, pixels: 40) { done.resume(returning: $0) }
            }
        }
    }
}
