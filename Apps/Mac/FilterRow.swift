import AppKit
import IndexKit
import SwiftUI
import VaultKit

// MARK: What filters a place

extension VaultModel {
    /// The notes filtering looks through: in a folder, those in the folders inside it too (not
    /// only the ones listed in it before anything filters them).
    var filterScope: [Note] {
        switch place {
        case .folder(let path): store.notes(inside: path)
        case .saved(let id): store.savedFilter(id).map { store.notes(inside: $0.folder ?? "") } ?? []
        // One column's top: the whole vault. (In two, it's Inbox.)
        case .allNotes where browsingStyle == .singleColumn: notes
        default: notes(in: place)
        }
    }

    /// The notes a place's list has before anything filters them.
    var listedNotes: [Note] { isFiltering || place.isSaved ? filterScope : notes(in: place) }

    /// The place whose filters show here: a saved filter's are its folder's.
    private var filterHome: SidebarPlace {
        guard case .saved(let id) = place else { return place }
        return store.savedFilter(id)?.folder.map { .folder($0) } ?? .everything
    }

    /// Whether a place offers properties to filter by. (Not Inbox: what's there has yet to be
    /// given any.)
    private var offersFilters: Bool {
        switch filterHome {
        case .folder(let path): store.specialFolder(at: path) == nil
        case .everything, .tag, .kind, .propertyValue: true
        default: false
        }
    }

    /// The folder whose settings say which filters show here ("" for every note), if any do.
    var filterFolder: String? {
        switch filterHome {
        case .folder(let path): path
        case .everything: ""
        default: nil
        }
    }

    /// How many properties are offered at most: three, Unread counting as one.
    var filterLimit: Int { tracksReading(place) ? 2 : 3 }

    /// The properties to filter by here: those chosen for the folder, else those Point picked
    /// when it last looked at these notes (kept, so the row is there at once and stays as it is).
    var offeredFilters: [String] {
        guard offersFilters else { return [] }
        if let chosen = filterFolder.flatMap({ store.sidebar.folders[$0]?.filters }) { return Array(chosen.prefix(3)) }
        return Array((filterPicks[filterHome.key] ?? []).prefix(filterLimit))
    }

    // MARK: Any or all

    /// Whether a note must have every value picked of a property, not just one of them.
    func matchesAll(of property: String) -> Bool { hasFilterToken(FilterText.term(matchingAll: property)) }

    func setMatchesAll(_ all: Bool, of property: String) {
        guard all != matchesAll(of: property) else { return }
        toggleFilterToken(FilterText.term(matchingAll: property))
    }

    /// Whether any or all is worth asking: of a property some notes here have several values of.
    /// (A note has one type, and one status.)
    func offersMatchingAll(of property: String) -> Bool {
        if matchesAll(of: property) { return true }
        guard property.lowercased() != store.kinds.property.lowercased(), let found = filterFacets?.property(property) else { return false }
        return found.values.reduce(0) { $0 + $1.count } > found.noteCount
    }

    /// Takes away what filters by a property.
    func clearFilter(of property: String) {
        let own = Set(terms(of: property))
        filterTokens.removeAll { own.contains($0) }
    }

    /// Point's own picks, from what the notes here have.
    func pickFilters(from facets: FilterFacets, among count: Int) {
        // Nothing known of them yet (the vault's still being read): the last picks stand.
        guard offersFilters, count > 0, !facets.properties.isEmpty else { return }
        let key = filterHome.key, kept = filterPicks[key] ?? []
        let picked = facets.goodFilters(among: count, limit: filterLimit, keeping: kept)
        if picked != kept { filterPicks[key] = picked }
    }

    /// By place, on this Mac: worked out from the notes, so not kept with the vault.
    private var filterPicks: [String: [String]] {
        get { filterPicksKey.flatMap { UserDefaults.standard.dictionary(forKey: $0) as? [String: [String]] } ?? [:] }
        set { if let key = filterPicksKey { UserDefaults.standard.set(newValue, forKey: key) } }
    }

    private var filterPicksKey: String? { root.map { "filterPicks." + VaultStore.vaultKey($0) } }

    /// Shows a property in the row for this folder, or stops: the choice then stands instead of
    /// Point's.
    func setOffered(_ property: String, _ shown: Bool) {
        guard let folder = filterFolder else { return }
        var chosen = offeredFilters.filter { $0.caseInsensitiveCompare(property) != .orderedSame }
        if shown { chosen = Array(chosen.prefix(2)) + [property] }
        store.changeSidebar("Couldn’t change the filters shown") { $0.setLook(of: folder) { $0.filters = chosen } }
    }

    /// Back to Point's own choice.
    func resetOffered() {
        guard let folder = filterFolder else { return }
        store.changeSidebar("Couldn’t change the filters shown") { $0.setLook(of: folder) { $0.filters = nil } }
    }

    // MARK: One property

    /// The terms about a property, as `Topics ▾` shows and sets them.
    func terms(of property: String) -> [String] {
        filterTokens.filter { FilterText.reading($0)?.property == property.lowercased() }
    }

    /// Filters by one value (nil: by not having the property), instead of any other, or with
    /// `adding`, as well as them. Picked again, it's taken away.
    func pick(_ value: String?, of property: String, adding: Bool) {
        let term = value.map { FilterText.term(property: property, is: $0) } ?? FilterText.term(without: property)
        let current = terms(of: property)
        let isOn = hasFilterToken(term)
        var tokens = filterTokens
        // Having no value can't go with having one.
        let replaces = !adding || value == nil || current.contains { FilterText.reading($0)?.value == nil }
        if isOn {
            tokens.removeAll { adding ? $0.lowercased() == term.lowercased() : current.contains($0) }
        } else if replaces, let index = tokens.firstIndex(where: current.contains) {
            // Where the last one was, so the terms keep their order.
            tokens[index] = term
            tokens = tokens.enumerated().filter { $0.offset == index || !current.contains($0.element) }.map(\.element)
        } else {
            tokens.append(term)
        }
        filterTokens = tokens
    }

    struct PropertyChoices {
        var values: [FilterFacets.Value]
        /// How many notes don't have it.
        var without: Int
        /// Whether that's listed: kept once it has been.
        var offersWithout: Bool
        /// For topics: how many each would show, in lower case, with those nested in it.
        var nestedCounts: [String: Int]?
    }

    /// A property's values among the notes the other filters leave, with how many each would
    /// show; asked of the index off the main thread. What's ticked is always among them, even
    /// where nothing's found, to be unticked.
    func choices(of property: String) async -> PropertyChoices? {
        let own = terms(of: property)
        guard let left = await notes(filteredBy: filterTokens.filter { !own.contains($0) }), let index = store.index else { return nil }
        let has = FilterText("has:" + property.lowercased()) { _ in true }
        guard let facets = try? await index.facets(of: left),
              let having = try? await index.notes(matching: NoteQuery(has.filters, sort: [])) else { return nil }
        let ids = Set(having)
        var values = facets.property(property)?.values ?? []
        var without = left.count { !ids.contains($0) }
        let offersWithout = without > 0 || hasFilterToken(FilterText.term(without: property))
        var counted = left
        // Where a note must have every value, each narrows what's left to add to it.
        if matchesAll(of: property), !own.isEmpty {
            guard let narrowed = await notes(filteredBy: filterTokens), let found = try? await index.facets(of: narrowed) else { return nil }
            let counts = Dictionary((found.property(property)?.values ?? []).map { ($0.value.lowercased(), $0.count) }) { a, _ in a }
            for at in values.indices { values[at].count = counts[values[at].value.lowercased()] ?? 0 }
            without = narrowed.count { !ids.contains($0) }
            counted = narrowed
        }
        for ticked in own.compactMap({ FilterText.reading($0)?.value }) where !values.contains(where: { $0.value.caseInsensitiveCompare(ticked) == .orderedSame }) {
            values.append(FilterFacets.Value(value: ticked, count: 0))
        }
        var choices = PropertyChoices(values: values, without: without, offersWithout: offersWithout)
        if property.lowercased() == TopicTree.property, !store.topicTree.isEmpty {
            let topics = store.topicsByNote
            choices.nestedCounts = store.topicTree.counts(ofNotes: counted.lazy.compactMap { topics[$0] })
        }
        return choices
    }

    /// The notes here that these terms, what's typed and Only Unread leave.
    private func notes(filteredBy terms: [String]) async -> [Note.ID]? {
        guard let index = store.index else { return nil }
        let filter = store.filter((terms + [noteFilter]).joined(separator: " "))
        let onlyUnread = filter.unread ?? (showsOnlyUnread ? true : nil)
        let looks = store.listLooks
        var worded: Set<Note.ID> = []
        if let text = filter.text {
            guard let found = try? await index.notes(matching: NoteQuery([text], sort: [])) else { return nil }
            worded = Set(found)
        }
        let left = filterScope.filter { note in
            guard filter.matchesTitle(note.title) || worded.contains(note.id) else { return false }
            guard let onlyUnread else { return true }
            let look = looks[note.id]
            return onlyUnread ? look?.isUnread == true : look?.readProperty != nil && look?.isUnread != true
        }.map(\.id)
        guard !filter.filters.isEmpty else { return left }
        guard let found = try? await index.notes(matching: NoteQuery(filter.filters, sort: [])) else { return nil }
        let ids = Set(found)
        return left.filter { ids.contains($0) }
    }

    // MARK: Saving

    /// Everything filtering the list, as terms to keep.
    var termsToSave: [String] {
        let typed = FilterText.splitting(noteFilter, finished: true) { self.isProperty($0) }
        return FilterText.withoutIdleMatchingAll(filterTokens + (showsOnlyUnread ? ["is:unread"] : []) + typed.terms
            + [FilterText.term(words: typed.rest)].compactMap { $0 })
    }

    /// Where a filter saved here would look, and what else makes it this place's (a tag, a
    /// type); nil where there's nothing to save.
    var savingPlace: (folder: String, terms: [String])? {
        switch place {
        case .folder(let path): (path, [])
        case .everything: ("", [])
        case .tag(let tag): ("", [FilterText.term(tag: tag)])
        case .kind(let property, let value), .propertyValue(let property, let value): ("", [FilterText.term(property: property, is: NoteKinds.shownValue(value))])
        case .saved(let id): store.savedFilter(id).map { ($0.folder ?? "", []) }
        default: nil
        }
    }

    /// Whether what filters the list differs from the saved filter it was opened from.
    var savedFilterChanged: Bool {
        guard case .saved(let id) = place, let saved = store.savedFilter(id) else { return false }
        return Set(termsToSave.map { $0.lowercased() }) != Set(saved.terms.map { $0.lowercased() })
    }

    /// Whether there's a filter here to save.
    var canSaveFilter: Bool {
        guard savingPlace != nil, !termsToSave.isEmpty else { return false }
        return place.isSaved ? savedFilterChanged : true
    }

    /// Asks for a name and icon, to keep what filters the list.
    func saveFilterAs() {
        guard let saving = savingPlace, !termsToSave.isEmpty else { return NSSound.beep() }
        editingSidebar = .newFilter(folder: saving.folder, terms: saving.terms + termsToSave)
    }

    /// The saved filter showing, changed to what filters the list now.
    func updateSavedFilter() {
        guard case .saved(let id) = place, !termsToSave.isEmpty else { return NSSound.beep() }
        let terms = termsToSave
        guard store.changeSidebar("Couldn’t update the filter", { settings in
            guard let index = settings.filters.firstIndex(where: { $0.id == id }) else { return }
            settings.filters[index].terms = terms
        }) else { return }
        noteFilter = ""
        filterTokens = terms
    }

    /// A name to start from: "Housing, Sam Lee".
    static func suggestedName(for terms: [String]) -> String {
        let name = terms.compactMap { term -> String? in
            if FilterText.propertyMatchingAll(term) != nil { return nil }
            if let (property, value, _) = FilterText.reading(term) { return value ?? "No " + property }
            return FilterText.label(of: term)
        }.joined(separator: ", ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

// MARK: The row

/// What a place's notes can be filtered by, above them: Unread where they're marked read, up
/// to three properties, each with its values, then anything else filtering the list, and at the
/// row's end, Clear while something does.
struct FilterRow: View {
    @EnvironmentObject private var model: VaultModel
    /// The filter's text and terms (see `FilterToolsState`): watched here, not through the model.
    @EnvironmentObject private var filterTools: FilterToolsState
    /// In one column, the terms are in the field too, so only the properties' show here.
    var showsOtherTerms = true

    /// In two columns, ⋯ is beside the search field above; in one, it's in the row.
    var hasOptions = false

    /// Whether there's anything to show for the place.
    static func isShown(for model: VaultModel) -> Bool {
        if model.listsArrangedTags { return false }
        return !model.offeredFilters.isEmpty || !model.filterTokens.isEmpty || model.tracksReading(model.place) || model.canClearFilters
    }

    var body: some View {
        let offered = model.offeredFilters
        let shown = Set(offered.map { $0.lowercased() })
        let tracks = model.tracksReading(model.place)
        let others = !showsOtherTerms ? [] : model.filterTokens.filter { term in
            if tracks, term.lowercased() == "is:unread" { return false }
            if FilterText.propertyMatchingAll(term) != nil { return false }
            return !(FilterText.reading(term).map { shown.contains($0.property) } ?? false)
        }
        HStack(alignment: .top, spacing: 6) {
            ChipFlowLayout(spacing: 6, lineSpacing: FilterChip.lineSpacing) {
                if tracks { UnreadPill() }
                ForEach(offered, id: \.self) { PropertyPill(property: $0) }
                ForEach(others, id: \.self) { FilterChip(term: $0) }
                if hasOptions { MoreFiltersButton() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.canClearFilters { ClearFiltersButton() }
        }
        // Asked for as the row shows, for ⋯ and to pick the filters.
        .onAppear { _ = model.filterFacets }
        .onChange(of: model.place) { _ = model.filterFacets }
        // And again as the index learns more: opened while a vault is first being read, there
        // was nothing to pick from.
        .onReceive(model.store.$indexGeneration) { _ in DispatchQueue.main.async { _ = model.filterFacets } }
    }
}

/// At the row's end: takes every filter away at once. In a saved filter that's been changed, Reset.
private struct ClearFiltersButton: View {
    @EnvironmentObject private var model: VaultModel
    @State private var isHovering = false

    var body: some View {
        Button { model.clearAllFilters() } label: {
            Text(model.place.isSaved ? "Reset" : "Clear")
                .font(.callout)
                .foregroundStyle(isHovering ? .primary : .secondary)
                .fixedSize()
                .padding(.horizontal, 6)
                .frame(height: FilterChip.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(model.place.isSaved ? "Back to the filter as saved" : "Clear every filter (Escape)")
    }
}

/// An icon that's one of the row's buttons, shaped as they are: the row starts in line with
/// the title above it, whether a chip or an icon is first.
private struct PillIcon: View {
    @ObservedObject private var lightness = Lightness.shared
    let symbol: String
    var isOn = false
    @State private var isHovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .frame(width: 28, height: FilterChip.height)
            .background { if isOn { FilterFace() } else { ChipShape.filter.fill(Color.primary.opacity(isHovering ? 0.1 : lightness.look.fillsFilters ? 0.05 : 0)) } }
            .contentShape(ChipShape.filter)
            .onHover { isHovering = $0 }
    }
}

/// The look of the row's buttons: quiet, and coloured while filtering.
private struct PillLabel: View {
    @ObservedObject private var lightness = Lightness.shared
    let text: String
    let isOn: Bool
    var arrow = true
    /// Room for × at its end.
    var hasRemove = false
    static let removeWidth: CGFloat = 20
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .lineLimit(1)
                .truncationMode(.middle)
                .raisedInChip()
            if arrow {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
            }
        }
        .font(.callout)
        .padding(.leading, 8)
        .padding(.trailing, hasRemove ? Self.removeWidth : 8)
        .frame(height: FilterChip.height)
        .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        .background { if isOn { FilterFace(isLit: isHovering) } else { ChipShape.filter.fill(Color.primary.opacity(isHovering ? 0.1 : lightness.look.fillsFilters ? 0.05 : 0)) } }
        .contentShape(ChipShape.filter)
        .onHover { isHovering = $0 }
    }
}

private struct UnreadPill: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState

    var body: some View {
        let isOn = model.showsOnlyUnread || model.hasFilterToken("is:unread")
        Button { model.toggleOnlyUnread() } label: { PillLabel(text: "Unread", isOn: isOn, arrow: false) }
            .buttonStyle(.plain)
            .help(isOn ? "Show read notes too" : "Only unread notes")
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// `Topics ▾`, or while it filters, what by, and × to stop: `Housing ×`, `Housing or Repairs ×`,
/// `Housing +2 ×`.
private struct PropertyPill: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState
    let property: String
    @State private var isOpen = false

    /// What it filters by: one value, two with what joins them, or the first and how many more.
    private static func label(of terms: [String], matchingAll: Bool) -> String? {
        let names = terms.compactMap { FilterText.reading($0) }.map { $0.value ?? "No " + $0.property }
        switch names.count {
        case 0: return nil
        case 1: return names[0]
        case 2: return names.map { $0.count > 18 ? $0.prefix(17).trimmingCharacters(in: .whitespaces) + "…" : $0 }.joined(separator: matchingAll ? " and " : " or ")
        default: return "\(names[0]) +\(names.count - 1)"
        }
    }

    static func name(_ property: String) -> String { property.prefix(1).uppercased() + property.dropFirst() }

    var body: some View {
        let terms = model.terms(of: property)
        let label = Self.label(of: terms, matchingAll: model.matchesAll(of: property)) ?? Self.name(property)
        Button { isOpen.toggle() } label: { PillLabel(text: label, isOn: !terms.isEmpty, arrow: terms.isEmpty, hasRemove: !terms.isEmpty) }
            .buttonStyle(.plain)
            .overlay(alignment: .trailing) {
                if !terms.isEmpty, LightLook.now.isOneShape {
                    ChipRemove(help: "Remove") { model.clearFilter(of: property) }
                        .accessibilityLabel("Remove \(label)")
                } else if !terms.isEmpty {
                    Button { model.clearFilter(of: property) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: PillLabel.removeWidth, height: FilterChip.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove")
                    .accessibilityLabel("Remove \(label)")
                }
            }
            .help(terms.isEmpty ? "Filter by \(property.lowercased())" : terms.map { FilterText.label(of: $0) }.joined(separator: ", "))
            .accessibilityLabel(terms.isEmpty ? "Filter by \(property)" : "\(Self.name(property)): \(label)")
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugValues"))) { if $0.object as? String == property { isOpen = true } }
            #endif
            // From the chip's start: it widens as values are ticked, and the pop-out stays put.
            .popover(isPresented: $isOpen, attachmentAnchor: .rect(.rect(CGRect(x: 0, y: 0, width: 56, height: FilterChip.height))), arrowEdge: .bottom) {
                PropertyValuesList(property: property)
                    .environmentObject(model)
                    .environmentObject(model.filterTools)
            }
    }
}

/// A property's values to filter by, most used first, each with how many notes it would show:
/// a click (or Return) ticks one or unticks it, and the pop-out stays, for as many as are wanted.
/// With many, a field finds one; at the foot, whether notes need any of them or all.
private struct PropertyValuesList: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState
    let property: String
    @State private var choices: VaultModel.PropertyChoices?
    @State private var search = ""
    @State private var highlighted: Int?
    @FocusState private var isSearching: Bool
    /// All, chosen before anything's ticked: there's no filter yet to say it of.
    @State private var wantsAll = false

    private static var rowHeight: CGFloat { menuRow(26) }
    private static let mostRows = 12
    /// The rows' and the field's room from the pop-out's edge, and their corners: together,
    /// the pop-out's own corner, so the two curves run side by side.
    fileprivate static var inset: CGFloat { Corners.popoverInset(8) }
    fileprivate static var cornerRadius: CGFloat { menuCorner(9) }

    /// A value to pick; nil for having none.
    private struct Row: Identifiable {
        let value: String?
        let label: String
        let count: Int
        /// Topics nested in others, and those above it, down to it (one can be in two).
        var above: [String] = []
        var unfolds = false
        /// Found by its name, away from its place in the tree: what it's part of.
        var place: String?
        var id: String { value.map { "=" + (above + [$0]).joined(separator: "\u{1F}").lowercased() } ?? "none" }
    }

    /// Topics unfolded, by their rows' IDs.
    @State private var unfolded: Set<String> = []

    /// Topics as the tree has them: those with any notes here, or ticked, the most notes first.
    /// Their order holds while the pop-out's open.
    private func nestedRows(_ choices: VaultModel.PropertyChoices, words: [Substring]) -> [Row] {
        let tree = model.store.topicTree, counts = choices.nestedCounts ?? [:], order = nestedOrder
        let ticked = tickedTopics
        let has: (String) -> Bool = { order[$0.lowercased()] != nil || ticked.contains($0.lowercased()) }
        func sorted(_ names: [String]) -> [String] {
            names.filter(has).sorted {
                let a = order[$0.lowercased()] ?? 0, b = order[$1.lowercased()] ?? 0
                return a != b ? a > b : $0.localizedStandardCompare($1) == .orderedAscending
            }
        }
        func row(_ name: String, above: [String]) -> Row {
            Row(value: name, label: name, count: counts[name.lowercased()] ?? 0, above: above, unfolds: tree.children(of: name).contains(where: has))
        }
        let unplaced = choices.values.map(\.value).filter { !tree.contains($0) }
        guard words.isEmpty else {
            return sorted(tree.names + unplaced).filter { name in words.allSatisfy { name.lowercased().contains($0) } }.map {
                Row(value: $0, label: $0, count: counts[$0.lowercased()] ?? 0, place: tree.parent(of: $0))
            }
        }
        var rows: [Row] = []
        func add(_ names: [String], above: [String]) {
            for name in names where !above.contains(name) {
                let row = row(name, above: above)
                rows.append(row)
                if row.unfolds, unfolded.contains(row.id) { add(sorted(tree.children(of: name)), above: above + [name]) }
            }
        }
        // What was ticked when it opened comes first, as for any property.
        let top = sorted(tree.children(of: nil) + tree.stranded + unplaced)
        let first = top.filter { name in firstTopics.contains(name.lowercased()) }
        add(first + top.filter { !first.contains($0) }, above: [])
        return rows
    }

    /// How many notes each topic had when first listed, which orders them.
    @State private var nestedOrder: [String: Int] = [:]
    @State private var firstTopics: Set<String> = []

    /// The topics ticked, in lower case.
    private var tickedTopics: Set<String> {
        Set(model.terms(of: property).compactMap { FilterText.reading($0)?.value?.lowercased() })
    }

    /// Topics found already by one they're nested in that's ticked.
    private var coveredTopics: Set<String> {
        guard choices?.nestedCounts != nil else { return [] }
        return Set(tickedTopics.flatMap { model.store.topicTree.nested(in: $0) }.map { $0.lowercased() })
    }

    /// First listed: what's ticked is in sight, those it's nested in unfolded.
    private func arrangeTopics(_ counts: [String: Int]) {
        guard nestedOrder.isEmpty else {
            // Another filter gone, topics can be here that weren't.
            for (name, count) in counts where nestedOrder[name] == nil { nestedOrder[name] = count }
            return
        }
        nestedOrder = counts
        let tree = model.store.topicTree
        for name in tickedTopics {
            let path = tree.path(to: name)
            firstTopics.insert((path.first ?? name).lowercased())
            for at in path.indices { unfolded.insert(Row(value: path[at], label: "", count: 0, above: Array(path[..<at])).id) }
        }
    }

    private func fold(_ row: Row) {
        if unfolded.remove(row.id) == nil { unfolded.insert(row.id) }
    }

    private var rows: [Row] {
        guard let choices else { return [] }
        if choices.nestedCounts != nil {
            let words = search.lowercased().split(separator: " "), none = "No " + property.lowercased()
            let without = choices.offersWithout && words.allSatisfy { none.lowercased().contains($0) }
            return nestedRows(choices, words: words) + (without ? [Row(value: nil, label: none, count: choices.without)] : [])
        }
        let words = search.lowercased().split(separator: " ")
        var rows = choices.values.map { Row(value: $0.value, label: $0.value, count: $0.count) }
        if choices.offersWithout { rows.append(Row(value: nil, label: "No " + property.lowercased(), count: choices.without)) }
        guard !words.isEmpty else { return rows }
        return rows.filter { row in words.allSatisfy { row.label.lowercased().contains($0) } }
    }

    private func isOn(_ row: Row) -> Bool {
        model.hasFilterToken(row.value.map { FilterText.term(property: property, is: $0) } ?? FilterText.term(without: property))
    }

    private func pick(_ row: Row) {
        model.pick(row.value, of: property, adding: true)
        if wantsAll, row.value != nil { model.setMatchesAll(true, of: property) }
    }

    /// The values as they were listed, with how many each would show now: ticking one doesn't
    /// move the rest from under the pointer. First listed, what's ticked comes first.
    private func updated(_ found: VaultModel.PropertyChoices) -> VaultModel.PropertyChoices {
        guard let choices else {
            let on = found.values.filter { model.hasFilterToken(FilterText.term(property: property, is: $0.value)) }
            var first = found
            first.values = on + found.values.filter { !on.contains($0) }
            return first
        }
        let counts = Dictionary(found.values.map { ($0.value.lowercased(), $0.count) }) { a, _ in a }
        let listed = Set(choices.values.map { $0.value.lowercased() })
        var next = choices
        next.values = choices.values.map { value in
            var value = value
            value.count = counts[value.value.lowercased()] ?? 0
            return value
        } + found.values.filter { !listed.contains($0.value.lowercased()) }
        next.without = found.without
        next.nestedCounts = found.nestedCounts
        next.offersWithout = choices.offersWithout || found.offersWithout
        return next
    }

    var body: some View {
        let rows = rows, covered = coveredTopics
        // Room for the arrows, where any topic unfolds.
        let isNested = search.isEmpty && rows.contains(where: \.unfolds)
        let hasField = (choices?.values.count ?? 0) > 8
        VStack(spacing: 0) {
            if hasField {
                // Its icon over the ticks and its text over the values.
                HStack(spacing: ValueRow.spacing) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: ValueRow.tickWidth)
                    TextField("Find in \(property.lowercased())", text: $search)
                    .textFieldStyle(.plain)
                    .focused($isSearching)
                    .onAppear { DispatchQueue.main.async { isSearching = true } }
                    .onChange(of: search) { _ in highlighted = search.isEmpty ? nil : 0 }
                    .onSubmit { if let highlighted, rows.indices.contains(highlighted) { pick(rows[highlighted]); search = "" } }
                    .onKeyPress(.downArrow) { move(1, in: rows) }
                    .onKeyPress(.upArrow) { move(-1, in: rows) }
                    .onKeyPress(.rightArrow) { fold(highlighted, in: rows, open: true) }
                    .onKeyPress(.leftArrow) { fold(highlighted, in: rows, open: false) }
                }
                .padding(.horizontal, ValueRow.sidePadding)
                .frame(height: 28)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
                .padding(Self.inset)
            }
            if choices == nil {
                ProgressView().controlSize(.small).padding(16)
            } else if rows.isEmpty {
                Text("No matches").foregroundStyle(.secondary).padding(16)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                ValueRow(label: row.label, count: row.count, isOn: isOn(row), isQuiet: row.value == nil,
                                         isHighlighted: highlighted == index, place: row.place,
                                         isCovered: row.value.map { covered.contains($0.lowercased()) } ?? false,
                                         depth: row.above.count, hasArrows: isNested,
                                         unfold: row.unfolds ? { fold(row) } : nil, isUnfolded: unfolded.contains(row.id)) { pick(row) }
                                    .frame(height: Self.rowHeight)
                                    .lightsWhenPointedAt(index, $highlighted)
                            }
                        }
                        .padding(.horizontal, Self.inset)
                        .padding(.top, hasField ? 0 : Self.inset)
                        .padding(.bottom, Self.inset)
                    }
                    .frame(height: CGFloat(min(rows.count, Self.mostRows)) * Self.rowHeight + (hasField ? 1 : 2) * Self.inset)
                    .lineWhenScrolled(isShown: hasField)
                    .onChange(of: highlighted) { index in
                        if let index, rows.indices.contains(index), !MenuPointer.isInUse { scroller.scrollTo(rows[index].id) }
                    }
                }
            }
            if model.offersMatchingAll(of: property) {
                Divider()
                MatchChoice(isAll: wantsAll || model.matchesAll(of: property)) { all in
                    wantsAll = all
                    model.setMatchesAll(all, of: property)
                }
            }
        }
        .frame(width: choices?.nestedCounts == nil ? 260 : 300)
        .task(id: model.filterTokens) {
            guard let found = await model.choices(of: property) else { return }
            if let counts = found.nestedCounts { arrangeTopics(counts) }
            choices = updated(found)
        }
        .onAppear { wantsAll = model.matchesAll(of: property) }
    }

    private func move(_ step: Int, in rows: [Row]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        highlighted = highlighted.map { ($0 + step + rows.count) % rows.count } ?? (step > 0 ? 0 : rows.count - 1)
        return .handled
    }

    /// → and ← unfold and fold the topic highlighted, while nothing's typed for them to move in.
    private func fold(_ index: Int?, in rows: [Row], open: Bool) -> KeyPress.Result {
        guard search.isEmpty, let index, rows.indices.contains(index), rows[index].unfolds, unfolded.contains(rows[index].id) != open else { return .ignored }
        fold(rows[index])
        return .handled
    }
}

/// At the foot of a property's values: `Match any all`, the one that applies shaded.
private struct MatchChoice: View {
    let isAll: Bool
    let choose: (Bool) -> Void
    @FocusState private var focused: String?

    var body: some View {
        HStack(spacing: 2) {
            Text("Match").foregroundStyle(.secondary).padding(.trailing, 4)
            choice("any", isOn: !isAll, help: "Notes with at least one of those ticked") { choose(false) }
            choice("all", isOn: isAll, help: "Only notes with every one of those ticked") { choose(true) }
            Spacer(minLength: 0)
        }
        .font(.caption)
        // In line with the tick boxes (drawn a point inside their width).
        .padding(.leading, PropertyValuesList.inset + ValueRow.sidePadding + 1)
        .frame(height: 30)
    }

    private func choice(_ label: String, isOn: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .underline(focused == label)
                .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(Color.primary.opacity(isOn ? 0.09 : 0), in: ChipShape.filter)
                .contentShape(ChipShape.filter)
        }
        .buttonStyle(.plain)
        // Reached by the keyboard, underlined: the system's ring is as big as the choice.
        .focusEffectDisabled()
        .focused($focused, equals: label)
        .help(help)
        .accessibilityLabel("Match " + label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ValueRow: View {
    let label: String
    let count: Int
    let isOn: Bool
    let isQuiet: Bool
    let isHighlighted: Bool
    /// What a topic is part of, where it's found by name.
    var place: String?
    /// Found already by a topic ticked that it's nested in: a paler tick.
    var isCovered = false
    /// How deep a topic is nested, and its arrow, if others are nested in it.
    var depth = 0
    var hasArrows = false
    var unfold: (() -> Void)?
    var isUnfolded = false
    let action: () -> Void

    static let arrowWidth: CGFloat = 16
    static let indent: CGFloat = 16
    static let sidePadding: CGFloat = 8
    static let tickWidth: CGFloat = 15
    static let spacing: CGFloat = 6

    var body: some View {
        let isLit = isHighlighted
        let arrowRoom = hasArrows ? CGFloat(depth) * Self.indent + Self.arrowWidth : 0
        Button(action: action) {
            HStack(spacing: Self.spacing) {
                Image(systemName: isOn || isCovered ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(isLit ? AnyShapeStyle(.white) : isOn ? AnyShapeStyle(Color.accentColor)
                                     : isCovered ? AnyShapeStyle(Color.accentColor.opacity(0.4)) : AnyShapeStyle(.tertiary))
                    .frame(width: Self.tickWidth)
                    .padding(.leading, arrowRoom)
                Text(label)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isLit ? AnyShapeStyle(.white) : isQuiet || (count == 0 && !isOn) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                if let place {
                    Text(place)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(isLit ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                        .layoutPriority(-1)
                }
                Spacer(minLength: 8)
                Text(count.formatted())
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(isLit ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            .padding(.horizontal, Self.sidePadding)
            .frame(maxHeight: .infinity)
            .foregroundStyle(isLit ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: PropertyValuesList.cornerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityValue(isCovered && !isOn ? "Included" : "")
        // Over the row's own button, so a click on it only unfolds.
        .overlay(alignment: .leading) {
            if hasArrows, let unfold {
                Button(action: unfold) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isUnfolded ? 90 : 0))
                        .foregroundStyle(isLit ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                        .frame(width: Self.arrowWidth + 4)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, Self.sidePadding - 4 + CGFloat(depth) * Self.indent)
                .accessibilityLabel((isUnfolded ? "Fold " : "Unfold ") + label)
            }
        }
    }
}

/// ⋯, in one column's row: every other way to filter these notes, and saving what does.
private struct MoreFiltersButton: View {
    @EnvironmentObject private var model: VaultModel
    @State private var anchor = MenuAnchor.Holder()

    var body: some View {
        Button {
            guard let view = anchor.view else { return }
            FilterOptions.menu(for: model).popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
        } label: {
            PillIcon(symbol: "ellipsis")
                .background(MenuAnchor(holder: anchor))
        }
        .buttonStyle(.plain)
        .help("Save and more filters")
        .accessibilityLabel("Filter options")
    }
}

/// ⋯, beside the search field: what's wanted now and then. Saving the filter, every other way
/// to filter these notes, and which filters show under the field.
struct FilterOptionsButton: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState

    var body: some View {
        BarMenu("Filter options", systemImage: "ellipsis", help: "Save and more filters") { FilterOptions.menu(for: model) }
    }
}

@MainActor private enum FilterOptions {
    static func menu(for model: VaultModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if case .saved = model.place, model.savedFilterChanged {
            let update = BlockMenuItem("Update “\(model.title(for: model.place))”") { model.updateSavedFilter() }
            update.isEnabled = model.canSaveFilter
            menu.addItem(update)
            let another = BlockMenuItem("Save as New Filter…") { model.saveFilterAs() }
            another.isEnabled = model.canSaveFilter
            menu.addItem(another)
        } else if !model.place.isSaved, model.savingPlace != nil {
            let save = BlockMenuItem("Save Filter…") { model.saveFilterAs() }
            save.isEnabled = model.canSaveFilter
            menu.addItem(save)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        FilterMenuButton.addFilters(to: menu, for: model)
        guard let folder = model.filterFolder, let facets = model.filterFacets else { return menu }
        let offered = model.offeredFilters
        let choose = NSMenu()
        for property in facets.properties where FilterText.canWrite(property: property.name) && property.values.contains(where: { $0.count > 1 }) {
            let isShown = offered.contains { $0.caseInsensitiveCompare(property.name) == .orderedSame }
            let item = BlockMenuItem(PropertyPill.name(property.name)) { model.setOffered(property.name, !isShown) }
            item.state = isShown ? .on : .off
            choose.addItem(item)
        }
        if model.store.sidebar.folders[folder]?.filters != nil {
            choose.addItem(.separator())
            choose.addItem(BlockMenuItem("Let Point Choose") { model.resetOffered() })
        }
        let parent = NSMenuItem(title: "Filters Shown Here", action: nil, keyEquivalent: "")
        parent.submenu = choose
        menu.addItem(.separator())
        menu.addItem(parent)
        return menu
    }
}

extension View {
    /// On a scroll view: a line at its top once it's scrolled, between it and what's fixed above.
    func lineWhenScrolled(isShown: Bool = true) -> some View { modifier(LineWhenScrolled(isShown: isShown)) }
}

private struct LineWhenScrolled: ViewModifier {
    let isShown: Bool
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, now in isScrolled = now }
            .overlay(alignment: .top) {
                if isShown { Divider().opacity(isScrolled ? 1 : 0).allowsHitTesting(false) }
            }
    }
}
