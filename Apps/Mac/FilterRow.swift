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

    /// Point's own picks, from what the notes here have.
    func pickFilters(from facets: FilterFacets, among count: Int) {
        guard offersFilters else { return }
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
    }

    /// A property's values among the notes the other filters leave, with how many each would
    /// show; asked of the index off the main thread.
    func choices(of property: String) async -> PropertyChoices? {
        guard let index = store.index else { return nil }
        let own = Set(terms(of: property))
        let others = filterTokens.filter { !own.contains($0) } + [noteFilter]
        let filter = FilterText(others.joined(separator: " ")) { self.isProperty($0) }
        let onlyUnread = filter.unread ?? (showsOnlyUnread ? true : nil)
        let looks = store.listLooks
        var left = filterScope.filter { note in
            guard filter.matchesTitle(note.title) else { return false }
            guard let onlyUnread else { return true }
            let look = looks[note.id]
            return onlyUnread ? look?.isUnread == true : look?.readProperty != nil && look?.isUnread != true
        }
        if !filter.filters.isEmpty {
            guard let found = try? await index.notes(matching: NoteQuery(filter.filters, sort: [])) else { return nil }
            let ids = Set(found)
            left = left.filter { ids.contains($0.id) }
        }
        let has = FilterText("has:" + property.lowercased()) { _ in true }
        guard let facets = try? await index.facets(of: left.map(\.id)),
              let having = try? await index.notes(matching: NoteQuery(has.filters, sort: [])) else { return nil }
        let ids = Set(having)
        return PropertyChoices(values: facets.property(property)?.values ?? [], without: left.count { !ids.contains($0.id) })
    }

    // MARK: Saving

    /// Everything filtering the list, as terms to keep.
    var termsToSave: [String] {
        filterTokens + (showsOnlyUnread ? ["is:unread"] : []) + FilterText.tokens(noteFilter)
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
        let name = terms.map { term -> String in
            if let (property, value, _) = FilterText.reading(term) { return value ?? "No " + property }
            return FilterText.label(of: term)
        }.joined(separator: ", ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

// MARK: The row

/// What a place's notes can be filtered by, above them: Unread where they're marked read, up
/// to three properties, each with its values, then anything else filtering the list, ⋯ for the
/// rest, and Save while something filters it.
struct FilterRow: View {
    @EnvironmentObject private var model: VaultModel
    /// The filter's text and terms (see `FilterToolsState`): watched here, not through the model.
    @EnvironmentObject private var filterTools: FilterToolsState
    /// In one column, the terms are in the field too, so only the properties' show here.
    var showsOtherTerms = true

    /// In two columns, the row is asked for (the bar's button), so ⋯ is there even where Point
    /// offers no filters.
    var alwaysOffersMore = false

    /// Whether there's anything to show for the place.
    static func isShown(for model: VaultModel) -> Bool {
        !model.offeredFilters.isEmpty || !model.filterTokens.isEmpty || model.showsOnlyUnread || model.canSaveFilter
    }

    var body: some View {
        let offered = model.offeredFilters
        let shown = Set(offered.map { $0.lowercased() })
        let tracks = model.tracksReading(model.place)
        let others = !showsOtherTerms ? [] : model.filterTokens.filter { term in
            if tracks, term.lowercased() == "is:unread" { return false }
            return !(FilterText.reading(term).map { shown.contains($0.property) } ?? false)
        }
        ChipFlowLayout(spacing: 6, lineSpacing: 6) {
            if tracks { UnreadPill() }
            ForEach(offered, id: \.self) { PropertyPill(property: $0) }
            ForEach(others, id: \.self) { FilterChip(term: $0) }
            if !offered.isEmpty || alwaysOffersMore { MoreFiltersButton() }
            if model.canSaveFilter { SaveFilterButton() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Asked for as the row shows, for ⋯ and to pick the filters.
        .onAppear { _ = model.filterFacets }
        .onChange(of: model.place) { _ = model.filterFacets }
        // And again as the index learns more: opened while a vault is first being read, there
        // was nothing to pick from.
        .onReceive(model.store.$indexGeneration) { _ in DispatchQueue.main.async { _ = model.filterFacets } }
    }
}

/// At the right of the two-column list's filters: shows or hides the search field under them.
struct FilterSearchButton: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState
    @State private var isHovering = false

    var body: some View {
        let isOn = filterTools.isSearching
        Button { model.setFilterSearch(shown: !isOn) } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                // As tall as the chips, its centre under the sidebar button's.
                .frame(width: TopBar.iconSize, height: FilterChip.height)
                .background(Color.primary.opacity(isOn ? 0.1 : isHovering ? 0.05 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(isOn ? "Hide search" : "Search these notes (⇧⌘F)")
        .accessibilityLabel("Search these notes")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The look of the row's buttons: quiet, and coloured while filtering.
private struct PillLabel: View {
    let text: String
    let isOn: Bool
    var arrow = true
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .lineLimit(1)
                .truncationMode(.middle)
            if arrow {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .frame(height: FilterChip.height)
        .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        .background(isOn ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(Color.primary.opacity(isHovering ? 0.1 : 0.05)), in: Capsule())
        .contentShape(Capsule())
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

/// `Topics ▾`, or while it filters, what by: `Housing ▾`, `Housing +1 ▾`.
private struct PropertyPill: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState
    let property: String
    @State private var isOpen = false

    static func name(_ property: String) -> String { property.prefix(1).uppercased() + property.dropFirst() }

    var body: some View {
        let terms = model.terms(of: property)
        let first = terms.first.flatMap { FilterText.reading($0) }.map { $0.value ?? "No " + property.lowercased() }
        let label = first.map { terms.count > 1 ? "\($0) +\(terms.count - 1)" : $0 } ?? Self.name(property)
        Button { isOpen.toggle() } label: { PillLabel(text: label, isOn: !terms.isEmpty) }
            .buttonStyle(.plain)
            .help(terms.isEmpty ? "Filter by \(property.lowercased())" : terms.map { FilterText.label(of: $0) }.joined(separator: ", "))
            .accessibilityLabel(terms.isEmpty ? "Filter by \(property)" : "\(Self.name(property)): \(label)")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                PropertyValuesList(property: property) { isOpen = false }
                    .environmentObject(model)
                    .environmentObject(model.filterTools)
            }
    }
}

/// A property's values to filter by, most used first, each with how many notes it would show:
/// a click (or Return) picks one, a ⌘-click several. With many, a field finds one.
private struct PropertyValuesList: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var filterTools: FilterToolsState
    let property: String
    let close: () -> Void
    @State private var choices: VaultModel.PropertyChoices?
    @State private var search = ""
    @State private var highlighted: Int?
    @FocusState private var isSearching: Bool

    private static let rowHeight: CGFloat = 26
    private static let mostRows = 12

    /// A value to pick; nil for having none.
    private struct Row: Identifiable {
        let value: String?
        let label: String
        let count: Int
        var id: String { value.map { "=" + $0.lowercased() } ?? "none" }
    }

    private var rows: [Row] {
        guard let choices else { return [] }
        let words = search.lowercased().split(separator: " ")
        var rows = choices.values.map { Row(value: $0.value, label: $0.value, count: $0.count) }
        if choices.without > 0 { rows.append(Row(value: nil, label: "No " + property.lowercased(), count: choices.without)) }
        guard !words.isEmpty else { return rows }
        return rows.filter { row in words.allSatisfy { row.label.lowercased().contains($0) } }
    }

    private func isOn(_ row: Row) -> Bool {
        model.hasFilterToken(row.value.map { FilterText.term(property: property, is: $0) } ?? FilterText.term(without: property))
    }

    private func pick(_ row: Row) {
        let adding = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        model.pick(row.value, of: property, adding: adding)
        if !adding { close() }
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            if let choices, choices.values.count > 8 {
                TextField("Find in \(property.lowercased())", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearching)
                    .padding(8)
                    .onAppear { DispatchQueue.main.async { isSearching = true } }
                    .onChange(of: search) { _ in highlighted = search.isEmpty ? nil : 0 }
                    .onSubmit { if let highlighted, rows.indices.contains(highlighted) { pick(rows[highlighted]) } }
                    .onKeyPress(.downArrow) { move(1, in: rows) }
                    .onKeyPress(.upArrow) { move(-1, in: rows) }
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
                                         isHighlighted: highlighted == index) { pick(row) }
                                    .frame(height: Self.rowHeight)
                            }
                        }
                        .padding(5)
                    }
                    .frame(height: CGFloat(min(rows.count, Self.mostRows)) * Self.rowHeight + 10)
                    .onChange(of: highlighted) { index in
                        if let index, rows.indices.contains(index) { scroller.scrollTo(rows[index].id) }
                    }
                }
            }
        }
        .frame(width: 260)
        .task(id: model.filterTokens) { if let found = await model.choices(of: property) { choices = found } }
    }

    private func move(_ step: Int, in rows: [Row]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        highlighted = highlighted.map { ($0 + step + rows.count) % rows.count } ?? (step > 0 ? 0 : rows.count - 1)
        return .handled
    }
}

private struct ValueRow: View {
    let label: String
    let count: Int
    let isOn: Bool
    let isQuiet: Bool
    let isHighlighted: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let isLit = isHovering || isHighlighted
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(isOn ? 1 : 0)
                    .frame(width: 12)
                Text(label)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isLit ? AnyShapeStyle(.white) : isQuiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                Spacer(minLength: 8)
                Text(count.formatted())
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(isLit ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .foregroundStyle(isLit ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("⌘-click to pick several")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// ⋯: every other way to filter these notes, and which show in the row.
private struct MoreFiltersButton: View {
    @EnvironmentObject private var model: VaultModel
    @State private var anchor = MenuAnchor.Holder()

    var body: some View {
        Button {
            guard let view = anchor.view else { return }
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: FilterChip.height)
                .background(MenuAnchor(holder: anchor))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("More filters")
        .accessibilityLabel("More filters")
    }

    private func menu() -> NSMenu {
        let menu = FilterMenuButton.menu(for: model)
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

/// Save, at the row's end: names the filter and puts it in the sidebar; in a saved filter
/// that's been changed, updates it or saves another.
private struct SaveFilterButton: View {
    @EnvironmentObject private var model: VaultModel
    @State private var anchor = MenuAnchor.Holder()

    var body: some View {
        Button(action: save) {
            Text("Save")
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .frame(height: FilterChip.height)
                .background(MenuAnchor(holder: anchor))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.place.isSaved ? "Update this filter, or save another" : "Keep this filter in the sidebar")
    }

    private func save() {
        guard case .saved = model.place, let view = anchor.view else { return model.saveFilterAs() }
        let menu = NSMenu()
        menu.addItem(BlockMenuItem("Update “\(model.title(for: model.place))”") { model.updateSavedFilter() })
        menu.addItem(BlockMenuItem("Save as New…") { model.saveFilterAs() })
        menu.addItem(.separator())
        menu.addItem(BlockMenuItem("Undo Changes") { model.browse(model.place) })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }
}
