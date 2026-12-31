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
    var filterLimit: Int { FilterFacets.mostOffered(withUnread: tracksReading(place)) }

    /// The properties to filter by here: those chosen for the folder, else those Point picked
    /// when it last looked at these notes (kept, so the row is there at once and stays as it is).
    var offeredFilters: [String] {
        guard offersFilters else { return [] }
        return store.sidebar.offeredFilters(in: filterFolder, picks: filterPicks[filterHome.key] ?? [], limit: filterLimit)
    }

    // MARK: Any or all

    /// Whether a note must have every value picked of a property, not just one of them.
    func matchesAll(of property: String) -> Bool { filterTerms.matchesAll(of: property) }

    func setMatchesAll(_ all: Bool, of property: String) { filterTerms.setMatchesAll(all, of: property) }

    /// Whether any or all is worth asking (see `FilterTerms.offersMatchingAll`).
    func offersMatchingAll(of property: String) -> Bool {
        filterTerms.offersMatchingAll(of: property, kindProperty: store.kinds.property, facets: filterFacets)
    }

    /// Takes away what filters by a property.
    func clearFilter(of property: String) { filterTerms.clear(property) }

    /// Point's own picks, from what the notes here have.
    func pickFilters(from facets: FilterFacets, among count: Int) {
        guard offersFilters else { return }
        let key = filterHome.key, kept = filterPicks[key] ?? []
        guard let picked = facets.picks(among: count, limit: filterLimit, keeping: kept) else { return }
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
        let offered = offeredFilters
        store.changeSidebar("Couldn’t change the filters shown") { $0.setOffered(property, shown, in: folder, offered: offered) }
    }

    /// Back to Point's own choice.
    func resetOffered() {
        guard let folder = filterFolder else { return }
        store.changeSidebar("Couldn’t change the filters shown") { $0.resetOffered(in: folder) }
    }

    // MARK: One property

    /// The terms that pick values of a property, or not having it. (A tag typed, `#soup`, is
    /// one of `tags` too.)
    func terms(of property: String) -> [String] { filterTerms.picks(of: property) }

    /// Filters by one value (nil: by not having the property), instead of any other, or with
    /// `adding`, as well as them. Picked again, it's taken away. A tag takes the place of one
    /// it's inside, or that's inside it (see `FilterTerms`).
    func pick(_ value: String?, of property: String, adding: Bool) {
        filterTerms.pick(value, of: property, adding: adding, tree: store.topicTree)
    }

    /// A property's values among the notes the other filters leave, with how many each would
    /// show; asked of the index off the main thread.
    func choices(of property: String) async -> FilterChoices? {
        guard let index = store.index else { return nil }
        let filtering = NoteFiltering(notes: filterScope, terms: filterTerms, typed: noteFilter, onlyUnread: showsOnlyUnread, looks: store.listLooks,
                                      tagsByNote: store.topicsByNote, vocabulary: store.filterVocabulary)
        return await filtering.choices(of: property, in: index)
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
/// to three properties (Status, or once it filters, what by: see `PropertyFilter`), then
/// anything else filtering the list, and at the row's end, Clear while something does. While words are typed, filters they could mean take
/// their place, on one line, so the list below neither moves nor is covered.
struct FilterRow: View {
    @EnvironmentObject private var model: VaultModel
    /// The filter's text and terms (see `FilterToolsState`): watched here, not through the model.
    @EnvironmentObject private var filterTools: FilterToolsState
    var suggestions: [VaultModel.FilterSuggestion] = []
    var highlighted: Int?
    var pick: (VaultModel.FilterSuggestion) -> Void = { _ in }
    /// Told the room there is for them.
    var onWidth: (CGFloat) -> Void = { _ in }

    /// Whether there's anything to show for the place.
    static func isShown(for model: VaultModel) -> Bool {
        if model.listsArrangedTags { return false }
        return !model.offeredFilters.isEmpty || !model.filterTokens.isEmpty || model.tracksReading(model.place) || model.canClearFilters
    }

    var body: some View {
        let offered = model.offeredFilters
        let shown = Set(offered.map { $0.lowercased() })
        let tracks = model.tracksReading(model.place)
        let others = model.filterTokens.filter { term in
            if tracks, term.lowercased() == "is:unread" { return false }
            if FilterText.propertyMatchingAll(term) != nil { return false }
            return !(FilterText.picked(term).map { shown.contains($0.property) } ?? false)
        }
        HStack(alignment: .top, spacing: 6) {
            ChipFlowLayout(spacing: 5, lineSpacing: FilterChip.lineSpacing) {
                if tracks { UnreadPill() }
                ForEach(offered, id: \.self) { PropertyFilter(property: $0) }
                ForEach(others, id: \.self) { FilterChip(term: $0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(suggestions.isEmpty ? 1 : 0)
            .allowsHitTesting(suggestions.isEmpty)
            .accessibilityHidden(!suggestions.isEmpty)
            .overlay(alignment: .topLeading) {
                if !suggestions.isEmpty { FilterSuggestionChips(suggestions: suggestions, highlighted: highlighted, pick: pick) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { onWidth($0) }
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

/// Filters that the words being typed could mean, in the row's place: a click picks one, or Tab
/// and Return.
struct FilterSuggestionChips: View {
    let suggestions: [VaultModel.FilterSuggestion]
    let highlighted: Int?
    let pick: (VaultModel.FilterSuggestion) -> Void

    private static let most = 3
    private static let spacing: CGFloat = 6, countSpacing: CGFloat = 5, padding: CGFloat = 8

    /// The first few that fit on a line at their full width; always one, shortened if it must be.
    static func fitting(_ suggestions: [VaultModel.FilterSuggestion], in room: CGFloat) -> [VaultModel.FilterSuggestion] {
        let font = NSFont.preferredFont(forTextStyle: .callout)
        func width(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
        var used: CGFloat = 0, fitting: [VaultModel.FilterSuggestion] = []
        for suggestion in suggestions.prefix(most) {
            used += width(suggestion.label) + (suggestion.count.map { countSpacing + width($0.formatted()) } ?? 0) + padding * 2
            guard fitting.isEmpty || used <= room else { break }
            fitting.append(suggestion)
            used += spacing
        }
        return fitting
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                Chip(suggestion: suggestion, isOn: highlighted == index) { pick(suggestion) }
            }
        }
    }

    private struct Chip: View {
        let suggestion: VaultModel.FilterSuggestion
        let isOn: Bool
        let action: () -> Void
        @State private var isHovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: FilterSuggestionChips.countSpacing) {
                    Text(suggestion.label).lineLimit(1).truncationMode(.middle)
                    if let count = suggestion.count {
                        Text(count.formatted())
                            .monospacedDigit()
                            .fixedSize()
                            .foregroundStyle(isOn ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.tertiary))
                    }
                }
                .raisedInChip()
                .font(.callout)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .padding(.horizontal, FilterSuggestionChips.padding)
                .frame(height: FilterChip.height)
                .background(isOn ? Color.accentColor : Color.primary.opacity(isHovering ? 0.1 : 0.05), in: ChipShape.filter)
                .contentShape(ChipShape.filter)
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help("Filter by this (Tab, then Return)")
            .accessibilityLabel("Filter by " + suggestion.label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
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

/// The look of the row's buttons: a grey word, and a blue chip while filtering.
private struct PillLabel: View {
    let text: String
    let isOn: Bool
    /// Its pop-out is.
    var isOpen = false
    @State private var isHovering = false

    var body: some View {
        Text(text)
            .lineLimit(1)
            .truncationMode(.middle)
            .raisedInChip()
            .font(.callout)
            .padding(.horizontal, isOn ? 8 : 6)
            .frame(height: FilterChip.height)
            .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .background { if isOn { FilterFace(isLit: isHovering) } else { ChipShape.filter.fill(Color.primary.opacity(isHovering || isOpen ? 0.1 : LightLook.now.fillsFilters ? 0.05 : 0)) } }
            .contentShape(ChipShape.filter)
            .onHover { isHovering = $0 }
    }
}

private struct UnreadPill: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState

    var body: some View {
        let isOn = model.showsOnlyUnread || model.hasFilterToken("is:unread")
        Button { model.toggleOnlyUnread() } label: { PillLabel(text: "Unread", isOn: isOn) }
            .buttonStyle(.plain)
            .help(isOn ? "Show read notes too" : "Only unread notes")
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A property to filter by: its name, or once something's picked, one chip in its place that says
/// what: `#soup ×`, `#soup or #herbs ×`. A click on either opens its values, where more are added
/// and each is taken away; the chip's × takes them all. Chips side by side narrow each other, so
/// "or" and "and" are only ever inside one, about that property.
private struct PropertyFilter: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState
    let property: String
    @State private var isOpen = false

    static func name(_ property: String) -> String { property.prefix(1).uppercased() + property.dropFirst() }

    static func label(of term: String, in property: String) -> String {
        guard let value = FilterText.picked(term)?.value else { return "No " + property.lowercased() }
        return property.lowercased() == TopicTree.property ? "#" + value : value
    }

    var body: some View {
        let terms = model.terms(of: property)
        // One view whichever shows, so the pop-out stays as the last value is taken away in it.
        ZStack(alignment: .leading) {
            if terms.isEmpty {
                Button { isOpen.toggle() } label: { PillLabel(text: Self.name(property), isOn: false, isOpen: isOpen) }
                    .buttonStyle(.plain)
                    .help("Filter by \(property.lowercased())")
                    .accessibilityLabel("Filter by \(property.lowercased())")
            } else {
                PickedChip(property: property, terms: terms, isAll: model.matchesAll(of: property)) { isOpen.toggle() }
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugValues"))) { if $0.object as? String == property { isOpen = true } }
        #endif
        // From the chip's start: its width changes with what's picked, and the pop-out stays put.
        .popover(isPresented: $isOpen, attachmentAnchor: .rect(.rect(CGRect(x: 0, y: 0, width: 48, height: FilterChip.height))), arrowEdge: .bottom) {
            PropertyValuesList(property: property) { isOpen = false }
                .environmentObject(model)
                .environmentObject(model.filterTools)
        }
    }

    private struct PickedChip: View {
        @EnvironmentObject private var model: VaultModel
        let property: String
        let terms: [String]
        let isAll: Bool
        let open: () -> Void
        @State private var isHovering = false

        var body: some View {
            let names = terms.map { PropertyFilter.label(of: $0, in: property) }
            let whole = FilterText.summary(of: names, matchingAll: isAll, showing: names.count)
            HStack(spacing: 2) {
                Button(action: open) {
                    // As many names as fit on a line, then how many more.
                    ViewThatFits(in: .horizontal) {
                        ForEach(Array((1...names.count).reversed()), id: \.self) { count in
                            Text(FilterText.summary(of: names, matchingAll: isAll, showing: count))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .raisedInChip()
                    .padding(.leading, chipInset(8))
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(names.count > 1 ? whole : "Change, or add another")
                .accessibilityLabel("\(PropertyFilter.name(property)): \(whole)")
                ChipRemove(help: names.count > 1 ? "Remove all" : "Remove", action: remove)
                    .accessibilityLabel("Remove \(whole)")
            }
            .font(.callout)
            .foregroundStyle(Color.accentColor)
            .frame(height: FilterChip.height)
            .background { FilterFace(isLit: isHovering) }
            .onHover { isHovering = $0 }
            .contextMenu {
                if terms.count == 1, FilterText.picked(terms[0])?.value != nil {
                    Button("Leave Out") {
                        model.turnFilterRound(terms[0])
                    }
                }
                Button("Remove", action: remove)
            }
        }

        private func remove() { model.clearFilter(of: property) }
    }
}

/// A property's values to filter by, as a note's tags are chosen: those picked, each with a ×,
/// then a field to find another, over the rest, most used first, each with how many notes it
/// would show. A click, or Return, picks one and closes; a × leaves it open, to put another in
/// its place. Every property's is the same, however few values it has.
private struct PropertyValuesList: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState
    let property: String
    let close: () -> Void
    @State private var choices: FilterChoices?
    @State private var search = ""
    @State private var highlighted: Int?
    @FocusState private var isSearching: Bool

    private static var rowHeight: CGFloat { menuRow(26) }
    private static let mostRows = 12
    /// The rows' and the field's room from the pop-out's edge, and their corners: together,
    /// the pop-out's own corner, so the two curves run side by side.
    fileprivate static var inset: CGFloat { Corners.popoverInset(8) }
    fileprivate static var cornerRadius: CGFloat { menuCorner(9) }

    private var terms: [String] { model.terms(of: property) }

    /// All there is to pick besides those: worked out as the values come.
    @State private var all: [FilterChoices.Row] = []

    private func pick(_ row: FilterChoices.Row) {
        close()
        model.pick(row.value, of: property, adding: true)
    }

    private func remove(_ term: String) { model.filterTokens.removeAll { $0 == term } }

    var body: some View {
        let rows = FilterChoices.matching(search, in: all), terms = terms
        VStack(alignment: .leading, spacing: 0) {
            if !terms.isEmpty {
                ChipFlowLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(terms, id: \.self) { term in PickedValue(label: PropertyFilter.label(of: term, in: property)) { remove(term) } }
                }
                .padding([.horizontal, .top], Self.inset + 2)
            }
            if terms.count > 1, model.offersMatchingAll(of: property) {
                MatchChoice(isAll: model.matchesAll(of: property)) { model.setMatchesAll($0, of: property) }
                    .padding(.leading, Self.inset + 2)
                    .padding(.top, 6)
            }
            // What's picked over the line, what can be under it.
            if !terms.isEmpty { Divider().padding(.top, Self.inset + 2) }
            HStack(spacing: ValueRow.spacing) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: ValueRow.tickWidth)
                    .accessibilityHidden(true)
                TextField(terms.isEmpty ? "Find in \(property.lowercased())" : "Add another", text: $search)
                    .textFieldStyle(.plain)
                    .focused($isSearching)
                    .onAppear { DispatchQueue.main.async { isSearching = true } }
                    .onChange(of: search) { highlighted = search.isEmpty ? nil : 0 }
                    // With nothing typed or lit, Return is done.
                    .onSubmit { if let highlighted, rows.indices.contains(highlighted) { pick(rows[highlighted]) } else if search.isEmpty { close() } }
                    .onKeyPress(.downArrow) { move(1, in: rows) }
                    .onKeyPress(.upArrow) { move(-1, in: rows) }
                    // With nothing typed, the last one picked goes.
                    .onKeyPress(.delete) {
                        guard search.isEmpty, let last = terms.last else { return .ignored }
                        remove(last)
                        return .handled
                    }
            }
            .padding(.horizontal, ValueRow.sidePadding)
            .frame(height: 28)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
            .padding(Self.inset)
            if choices == nil {
                ProgressView().controlSize(.small).padding(16).frame(maxWidth: .infinity)
            } else if rows.isEmpty {
                Text(search.isEmpty ? "Nothing more to add" : "No matches")
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    // The field above has room of its own below it: as much over this as under.
                    .padding(.top, -Self.inset)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                ValueRow(label: row.label, count: row.count, isQuiet: row.value == nil,
                                         isHighlighted: highlighted == index, place: row.place) { pick(row) }
                                    .frame(height: Self.rowHeight)
                                    .lightsWhenPointedAt(index, $highlighted)
                            }
                        }
                        .padding([.horizontal, .bottom], Self.inset)
                    }
                    .frame(height: CGFloat(min(rows.count, Self.mostRows)) * Self.rowHeight + Self.inset)
                    .lineWhenScrolled()
                    .onChange(of: highlighted) { _, index in
                        if let index, rows.indices.contains(index), !MenuPointer.isInUse { scroller.scrollTo(rows[index].id) }
                    }
                }
            }
        }
        .frame(width: 260)
        // Again as one's taken away, or any turns to all.
        .task(id: model.filterTokens) {
            guard let found = await model.choices(of: property), !Task.isCancelled else { return }
            highlighted = search.isEmpty ? nil : 0
            all = found.rows(besides: model.filterTerms, tree: model.store.topicTree)
            choices = found
        }
    }

    private func move(_ step: Int, in rows: [FilterChoices.Row]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        highlighted = highlighted.map { ($0 + step + rows.count) % rows.count } ?? (step > 0 ? 0 : rows.count - 1)
        return .handled
    }
}

private struct ValueRow: View {
    let label: String
    let count: Int
    let isQuiet: Bool
    let isHighlighted: Bool
    /// The tag it's part of, in grey.
    var place: String?
    let action: () -> Void

    static let sidePadding: CGFloat = 8
    static let tickWidth: CGFloat = 15
    static let spacing: CGFloat = 6

    var body: some View {
        let isLit = isHighlighted
        Button(action: action) {
            HStack(spacing: Self.spacing) {
                Text(label)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isLit ? AnyShapeStyle(.white) : isQuiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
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
            .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: PropertyValuesList.cornerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One that's picked, at the top of the pop-out, as a note's tags are in theirs.
private struct PickedValue: View {
    let label: String
    let remove: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 2) {
            Text(label)
                .lineLimit(1)
                .truncationMode(.middle)
                .raisedInChip()
                .padding(.leading, chipInset(8))
            ChipRemove(help: "Remove", action: remove)
                .accessibilityLabel("Remove \(label)")
        }
        .font(.callout)
        .foregroundStyle(Color.accentColor)
        .frame(height: FilterChip.height)
        .background { FilterFace(isLit: isHovering) }
        .onHover { isHovering = $0 }
    }
}

/// `Match any all`, under what's picked, the one that applies shaded.
private struct MatchChoice: View {
    let isAll: Bool
    let choose: (Bool) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Text("Match").foregroundStyle(.secondary)
            choice("any", isOn: !isAll, help: "Notes with at least one of these") { choose(false) }
            choice("all", isOn: isAll, help: "Only notes with every one of these") { choose(true) }
        }
        .font(.callout)
    }

    private func choice(_ label: String, isOn: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .foregroundStyle(isOn ? .primary : .secondary)
                .padding(.horizontal, 5)
                .frame(height: FilterChip.height)
                .background(Color.primary.opacity(isOn ? 0.09 : 0), in: ChipShape.filter)
                .contentShape(ChipShape.filter)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel("Match " + label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
        FilterMenu.addFilters(to: menu, for: model)
        guard let folder = model.filterFolder, let facets = model.filterFacets else { return menu }
        let offered = model.offeredFilters
        let choose = NSMenu()
        for property in facets.choosable {
            let isShown = offered.contains { $0.caseInsensitiveCompare(property.name) == .orderedSame }
            let item = BlockMenuItem(PropertyFilter.name(property.name)) { model.setOffered(property.name, !isShown) }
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
