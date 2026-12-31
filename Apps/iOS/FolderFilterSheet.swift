import IndexKit
import SwiftUI
import VaultKit

/// A place's filter: a field that finds anything to filter by, then the likely values of a few
/// properties, each with how many notes it would show and a switch; the rest a page further
/// in. The tick, or pulling the sheet down, keeps what's picked; Discard changes, at the end,
/// leaves the place as it was.
struct FolderFilterSheet: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let place: PhoneStore.FilterPlace
    @State private var terms: FilterTerms
    /// The filter as the sheet opened, to go back to.
    private let started: [String]
    @State private var isDiscarded = false
    @State private var path: [Page] = []
    /// The properties laid out, and the others there are to filter by.
    @State private var offered: [String]?
    @State private var others: [String] = []
    @State private var choices: [String: FilterChoices] = [:]
    /// Each property's values in the order they were first shown, so nothing moves as they're picked.
    @State private var order: [String: [FilterChoices.Row]] = [:]
    @State private var left: Int?
    /// What's typed to find something to filter by.
    @State private var typed = ""
    @State private var isTyping = false
    /// All the values these notes have, and those looked for counted as the filter stands.
    @State private var facets = FilterFacets()
    @State private var counted: [String: FilterChoices] = [:]

    enum Page: Hashable { case values(String), more, saved }
    /// How many values are laid out, before the page of them all.
    private static let laidOut = 5

    init(place: PhoneStore.FilterPlace, terms: [String]) {
        self.place = place
        started = terms
        _terms = State(initialValue: FilterTerms(terms))
    }

    var body: some View {
        let total = store.notesToFilter(in: place).count, saved = store.savedFilters(in: place)
        NavigationStack(path: $path) {
            List {
                if !search.isEmpty { results } else {
                if !words.isEmpty { wordsSection }
                if tracksReading { readSection }
                ForEach(offered ?? [], id: \.self) { property in
                    if let rows = order[property], !rows.isEmpty { section(property, rows: rows) }
                }
                if offered != nil {
                    Section {
                        if !saved.isEmpty {
                            NavigationLink(value: Page.saved) { LabeledContent("Saved filters", value: saved.count.formatted()) }
                        }
                        NavigationLink(value: Page.more) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Dates and more")
                                let picked = FilterText.readout(of: terms.terms.filter { !isLaidOut($0) && !FilterText.isWords($0) }, capitalised: true)
                                if !picked.isEmpty { Text(picked).font(.subheadline).foregroundStyle(Color.accentColor).lineLimit(2) }
                            }
                        }
                    }
                    if !terms.terms.isEmpty || hasChanged {
                        Section {
                            if !terms.terms.isEmpty {
                                Button("Clear filters") { terms = FilterTerms() }
                                    .frame(maxWidth: .infinity)
                                    // (The line under it goes by its text, in the middle, if not told.)
                                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                            }
                            if hasChanged {
                                Button("Discard changes") {
                                    isDiscarded = true
                                    dismiss()
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
            .scrollDismissesKeyboard(.immediately)
            // The system's own, which it puts along the bottom of a sheet.
            .searchable(text: $typed, isPresented: $isTyping, prompt: "Tags, types, words and more")
            .background { RegularSearchType() }
            // The title stays, for how many notes are left as things found are switched on.
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .values(let property): FilterValuesPage(place: place, property: property, terms: $terms, left: left, total: total)
                case .more: FilterMorePage(terms: $terms, others: others, isLaidOut: isLaidOut, left: left, total: total)
                case .saved:
                    List(saved) { filter in
                        Button {
                            terms = FilterTerms(filter.terms)
                            path = []
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(filter.name).foregroundStyle(.primary)
                                Text(FilterText.readout(of: filter.terms, capitalised: true)).font(.subheadline).foregroundStyle(Color.secondary)
                            }
                        }
                    }
                    .navigationTitle("Saved filters")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .principal) { FilterTitle(title: "Saved filters", isFiltering: !terms.terms.isEmpty, left: left, total: total) } }
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) { FilterTitle(title: "Filter", isFiltering: !terms.terms.isEmpty, left: left, total: total) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .onDisappear { if !isDiscarded { withAnimation { store.setFilter(terms.terms, in: place) } } }
        .task(id: terms) { await count() }
        .task(id: [search] + terms.terms) { await countFound() }
        #if DEBUG
        .task {
            // `-PhoneFilterAdd type=Idea` picks that too.
            if let term = UserDefaults.standard.string(forKey: "PhoneFilterAdd") { terms.add(term, tree: store.tagTree) }
            // `-PhoneFilterTyped soup` types in its field.
            if let text = UserDefaults.standard.string(forKey: "PhoneFilterTyped") {
                try? await Task.sleep(for: .seconds(1))
                typed = text
                isTyping = true
            }
            // `-PhoneFilterPage more|saved|tags` goes on to that page.
            guard let page = UserDefaults.standard.string(forKey: "PhoneFilterPage") else { return }
            try? await Task.sleep(for: .seconds(1))
            path = [page == "more" ? .more : page == "saved" ? .saved : .values(page)]
        }
        #endif
    }

    // MARK: Finding

    private var search: String { typed.trimmingCharacters(in: .whitespaces) }
    private var words: [String] { terms.terms.filter(FilterText.isWords) }

    /// What's typed as words to find in the notes, then each property's values that match it.
    @ViewBuilder private var results: some View {
        if let term = FilterText.term(words: search) {
            Section {
                // (Then back to the filter, which shows them.)
                Button {
                    terms.add(term, tree: store.tagTree)
                    typed = ""
                    isTyping = false
                } label: {
                    Label("Notes with “\(search)” in them", systemImage: "text.magnifyingglass")
                }
            }
        }
        ForEach((offered ?? []) + others, id: \.self) { property in
            let rows = found(property).prefix(Self.laidOut)
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { row in
                        ValueRow(row: row, property: property, isOn: isOn(row, of: property), saysPlace: true) {
                            terms.pick(row.value, of: property, adding: true, tree: store.tagTree)
                        }
                    }
                } header: { Text(Self.title(property)) }
            }
        }
    }

    private func found(_ property: String) -> [FilterChoices.Row] {
        if let choices = choices[property] ?? counted[property] { return FilterChoices.matching(search, in: choices.rows(besides: FilterTerms(), tree: store.tagTree)) }
        // (Not counted yet. A count that doesn't allow for the filter would be wrong, so none's shown.)
        return FilterChoices.matching(search, in: (facets.property(property)?.values ?? []).map { .init(value: $0.value, label: $0.value, count: -1) })
    }

    /// Counts the values found of properties that aren't laid out, as those are already.
    private func countFound() async {
        guard !search.isEmpty, let index = store.searchIndex else { return }
        let filtering = store.filtering(in: place, by: terms)
        for property in others where !found(property).isEmpty {
            guard let choices = await filtering.choices(of: property, in: index), !Task.isCancelled else { return }
            counted[property] = choices
        }
    }

    static func title(_ property: String) -> String { property.prefix(1).uppercased() + property.dropFirst() }

    private var wordsSection: some View {
        Section {
            ForEach(words, id: \.self) { term in
                Toggle(FilterText.readout(of: [term]), isOn: Binding(get: { terms.contains(term) }, set: { if !$0 { terms.remove(term) } }))
            }
        } header: { Text("Words") }
    }

    // MARK: Values

    /// Whether any of these notes says when it was read.
    private var tracksReading: Bool { store.notesToFilter(in: place).contains { store.listLooks[$0.id]?.readProperty != nil } }

    private func isLaidOut(_ term: String) -> Bool {
        if ["is:unread", "is:read"].contains(term.lowercased()) { return tracksReading }
        guard let property = FilterText.propertyMatchingAll(term) ?? FilterText.picked(term)?.property else { return false }
        return (offered ?? []).contains { $0.lowercased() == property }
    }

    private var readSection: some View {
        Section {
            ForEach([("is:unread", "Unread"), ("is:read", "Read")], id: \.0) { term, label in
                Toggle(label, isOn: Binding(get: { terms.contains(term) }, set: { isOn in
                    // (One or the other.)
                    terms.terms.removeAll { $0.lowercased().hasPrefix("is:") }
                    if isOn { terms.add(term, tree: store.tagTree) }
                }))
            }
        } header: { Text("Reading") }
    }

    private func section(_ property: String, rows: [FilterChoices.Row]) -> some View {
        let counts = Dictionary((choices[property]?.rows(besides: FilterTerms(), tree: store.tagTree) ?? []).map { ($0.id, $0.count) }, uniquingKeysWith: { first, _ in first })
        // (No row for all of them in place of one more.) Those picked elsewhere come after.
        let most = rows.count == Self.laidOut + 1 ? rows.count : Self.laidOut
        let shown = rows.prefix(most) + rows.dropFirst(most).filter { isOn($0, of: property) }
        return Section {
            ForEach(shown) { row in
                ValueRow(row: .init(value: row.value, label: row.label, count: counts[row.id] ?? 0, place: row.place), property: property, isOn: isOn(row, of: property)) {
                    terms.pick(row.value, of: property, adding: true, tree: store.tagTree)
                }
            }
            if rows.count > most {
                NavigationLink(value: Page.values(property)) { Text("Show all \(rows.count.formatted())").foregroundStyle(Color.accentColor) }
            }
        } header: {
            Text(Self.title(property))
                .frame(maxWidth: .infinity, alignment: .leading)
                // With two or more picked, whether a note needs one of them or every one. (Over
                // the heading, so it's no taller, and nothing moves as this comes.)
                .overlay(alignment: .trailing) {
                    if terms.values(of: property).count > 1, terms.offersMatchingAll(of: property, kindProperty: store.kinds.property, facets: nil) {
                        Picker("Notes with", selection: Binding(get: { terms.matchesAll(of: property) }, set: { terms.setMatchesAll($0, of: property) })) {
                            Text("Any").tag(false)
                            Text("All").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 120)
                    }
                }
        }
    }

    private var hasChanged: Bool { Set(terms.terms) != Set(started) }

    private func isOn(_ row: FilterChoices.Row, of property: String) -> Bool {
        guard let value = row.value else { return terms.contains(FilterText.term(without: property)) }
        return terms.values(of: property).contains { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    /// Asks what's left, and what each value would show, as it's picked: a newer pick stops it.
    private func count() async {
        guard let index = store.searchIndex, store.canFilter else { return }
        let start = CACurrentMediaTime()
        let filtering = store.filtering(in: place, by: terms), tree = store.tagTree
        let made = CACurrentMediaTime()
        if let found = await filtering.left(in: index), !Task.isCancelled { left = found.count }
        let counted = CACurrentMediaTime()
        if offered == nil {
            guard let facets = try? await index.facets(of: filtering.notes.map(\.id)), !Task.isCancelled else { return }
            var properties = store.offeredFilters(in: place, facets: facets, noteCount: filtering.notes.count, withUnread: tracksReading)
            // Tags are always worth having here, if the notes have them.
            if !properties.contains(where: { $0.lowercased() == TopicTree.property }), facets.property(TopicTree.property)?.sharedValues.isEmpty == false {
                properties.append(TopicTree.property)
            }
            self.facets = facets
            others = facets.choosable.map(\.name).filter { name in !properties.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
            offered = properties
        }
        for property in offered ?? [] {
            guard let found = await filtering.choices(of: property, in: index), !Task.isCancelled else { return }
            choices[property] = found
            let rows = found.rows(besides: FilterTerms(), tree: tree), known = Set((order[property] ?? []).map(\.id))
            order[property, default: []] += rows.filter { !known.contains($0.id) }
            // One picked that no note has is still there to take off.
            for value in terms.values(of: property) where !(order[property] ?? []).contains(where: { $0.value?.caseInsensitiveCompare(value) == .orderedSame }) {
                order[property, default: []].append(.init(value: value, label: value, count: 0))
            }
        }
        #if DEBUG
        let end = CACurrentMediaTime()
        PhoneVault.log("filter sheet, \(filtering.notes.count) notes: ready in \(Int((made - start) * 1000)) ms, notes left in \(Int((counted - made) * 1000)), values in \(Int((end - counted) * 1000))")
        #endif
    }
}

/// A page's title, as the system's with a subtitle: how many notes the filter leaves, on every
/// page of the sheet, and blue while there is one, which the system's can't be.
private struct FilterTitle: View {
    let title: String
    let isFiltering: Bool
    /// (Nil until they're counted.)
    let left: Int?
    let total: Int

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(!isFiltering ? "Showing all \(total.formatted()) notes" : left.map { "Showing \($0.formatted()) of \(total.formatted()) notes" } ?? " ")
                .font(.caption.weight(isFiltering ? .semibold : .regular))
                .foregroundStyle(isFiltering ? Color.accentColor : Color.secondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.default, value: left)
        }
        .fixedSize()
    }
}

/// Gives the page's search field the usual body type. Along the bottom of a sheet, the system
/// makes it heavier than its fields elsewhere, and than Point's own, and SwiftUI has no say in it.
private struct RegularSearchType: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ finder: Finder, context: Context) { finder.find() }

    final class Finder: UIViewController {
        private var watch: NSKeyValueObservation?
        private weak var field: UITextField?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            find()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            find()
        }

        func find() {
            var page: UIViewController? = self
            while let next = page, next.navigationItem.searchController == nil { page = next.parent }
            guard let found = page?.navigationItem.searchController?.searchBar.searchTextField, found !== field else { return }
            field = found
            // (Set again whenever the system sets its own, as it does on going into the bar and
            // when the text size changes.)
            watch = found.observe(\.font, options: .initial) { field, _ in
                MainActor.assumeIsolated {
                    let usual = UIFont.preferredFont(forTextStyle: .body, compatibleWith: field.traitCollection)
                    if field.font != usual { field.font = usual }
                }
            }
        }
    }
}

/// A value in a list: how many notes it would show, and a switch.
private struct ValueRow: View {
    let row: FilterChoices.Row
    let property: String
    let isOn: Bool
    /// Says which tag it's in.
    var saysPlace = false
    let toggle: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { if $0 != isOn { toggle() } })) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.label)
                    if saysPlace, let place = row.place { Text("in \(place)").font(.footnote).foregroundStyle(Color.secondary) }
                }
                Spacer(minLength: 8)
                if row.count >= 0 { Text(row.count.formatted()).monospacedDigit().foregroundStyle(Color.secondary) }
            }
        }
        .disabled(row.count == 0 && !isOn)
    }
}

/// Every value of a property, to look through: tags as on the page of them all, each opened out
/// to those in it with its arrow. The search field finds one by name, as there can be hundreds.
private struct FilterValuesPage: View {
    @EnvironmentObject private var store: PhoneStore
    let place: PhoneStore.FilterPlace
    let property: String
    @Binding var terms: FilterTerms
    let left: Int?, total: Int
    @State private var choices: FilterChoices?
    /// The tags opened out, in lower case: at first, those with one picked in them.
    @State private var open: Set<String>?
    @AppStorage("tagSort") private var order = TagSort.name
    @State private var typed = ""
    @State private var isTyping = false

    private struct TagRow: Identifiable {
        let row: FilterChoices.Row, depth: Int, hasNested: Bool, id: String
    }

    var body: some View {
        let rows = choices?.rows(besides: FilterTerms(), tree: store.tagTree) ?? []
        let search = typed.trimmingCharacters(in: .whitespaces), isTags = property.lowercased() == TopicTree.property
        List {
            if isTags, search.isEmpty { tags(nested(rows)) } else {
                Section {
                    // (Found, a tag says which it's in, as it's not under it.)
                    ForEach(FilterChoices.matching(search, in: rows)) { row in
                        ValueRow(row: row, property: property, isOn: isOn(row), saysPlace: true) { pick(row) }
                            .swipeActions { leaveOut(row) }
                    }
                }
            }
        }
        .contentMargins(.top, 8, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .searchable(text: $typed, isPresented: $isTyping, prompt: "Search " + FolderFilterSheet.title(property).lowercased())
        .background { RegularSearchType() }
        .searchPresentationToolbarBehavior(.avoidHidingContent)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .overlay { if choices != nil, !search.isEmpty, FilterChoices.matching(search, in: rows).isEmpty { ContentUnavailableView.search(text: search) } }
        .navigationTitle(FolderFilterSheet.title(property))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { FilterTitle(title: FolderFilterSheet.title(property), isFiltering: !terms.terms.isEmpty, left: left, total: total) }
            // (What's found isn't nested.)
            let parents = isTags && search.isEmpty ? Set(rows.compactMap { $0.place?.lowercased() }) : []
            if !parents.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    let isAnyOpen = nested(rows).contains { $0.depth > 0 }
                    OpenAllButton(isAnyOpen: isAnyOpen) { open = isAnyOpen ? [] : parents }
                }
            }
        }
        .task(id: terms) {
            guard let index = store.searchIndex, let found = await store.filtering(in: place, by: terms).choices(of: property, in: index), !Task.isCancelled else { return }
            choices = found
        }
        #if DEBUG
        // `-PhoneFilterPageTyped ro` types in its field.
        .task {
            guard let text = UserDefaults.standard.string(forKey: "PhoneFilterPageTyped") else { return }
            try? await Task.sleep(for: .seconds(1))
            (typed, isTyping) = (text, true)
        }
        #endif
        .onAppear { if open == nil { open = Set(terms.values(of: property).flatMap { store.tagTree.above($0) }.map { $0.lowercased() }) } }
    }

    private func pick(_ row: FilterChoices.Row) { terms.pick(row.value, of: property, adding: true, tree: store.tagTree) }

    private func isOn(_ row: FilterChoices.Row) -> Bool {
        guard let value = row.value else { return terms.contains(FilterText.term(without: property)) }
        return terms.values(of: property).contains { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    @ViewBuilder private func leaveOut(_ row: FilterChoices.Row) -> some View {
        if let value = row.value {
            Button("Leave out") { terms.add(FilterText.toggled(FilterText.term(property: property, is: value)), tree: store.tagTree) }
        }
    }

    /// As on the tags page: a card for each at the top level, then those with no place, together,
    /// and having none.
    @ViewBuilder private func tags(_ rows: [TagRow]) -> some View {
        let unplaced = store.arrangesTags ? Set(store.unplacedTags.map { $0.lowercased() }) : []
        let cards = TagLayout.cards(rows) { $0.depth }
        let isLoose = { (card: [TagRow]) in card.count == 1 && !card[0].hasNested && card[0].row.value.map { unplaced.contains($0.lowercased()) } ?? true }
        ForEach(cards.filter { !isLoose($0) }, id: \.[0].id) { card in
            Section {
                ForEach(Array(card.enumerated()), id: \.element.id) { place, item in
                    tagRow(item, next: place + 1 < card.count ? card[place + 1].depth : nil)
                }
            }
        }
        .listSectionSpacing(TagLayout.gap)
        let loose = cards.filter(isLoose).flatMap { $0 }
        if !loose.isEmpty {
            Section {
                ForEach(loose) { tagRow($0, next: nil) }
            } header: {
                if loose.contains(where: { $0.row.value != nil }) { Text("Not placed yet") }
            }
        }
    }

    /// As the tags page's rows, with a switch.
    private func tagRow(_ item: TagRow, next: Int?) -> some View {
        let isOn = isOn(item.row), key = item.row.value?.lowercased() ?? "", isOpen = open?.contains(key) ?? false
        return HStack(spacing: 8) {
                TagArrow(tag: item.row.label, isOpen: item.hasNested ? isOpen : nil) {
                    withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .default) { open = (open ?? []).symmetricDifference([key]) }
                }
                Text(item.row.label).fontWeight(item.depth == 0 && item.row.value != nil ? .semibold : .regular)
                Spacer(minLength: 8)
                Text(item.row.count.formatted()).foregroundStyle(Color.secondary).monospacedDigit().lineLimit(1).fixedSize()
                Toggle(item.row.label, isOn: Binding(get: { isOn }, set: { if $0 != isOn { pick(item.row) } })).labelsHidden()
        }
        .padding(.leading, CGFloat(item.depth) * TagLayout.indent)
        .alignmentGuide(.listRowSeparatorLeading) { _ in TagLayout.line(under: item.depth, next: next) }
        .swipeActions { leaveOut(item.row) }
    }

    /// The tags in the tags page's order, with those in the opened ones under each.
    private func nested(_ rows: [FilterChoices.Row]) -> [TagRow] {
        let byName = Dictionary(rows.compactMap { row in row.value.map { ($0.lowercased(), row) } }, uniquingKeysWith: { first, _ in first })
        var inside: [String: [String]] = [:], top: [String] = []
        for row in rows {
            guard let value = row.value else { continue }
            if let place = row.place?.lowercased(), byName[place] != nil { inside[place, default: []].append(value) } else { top.append(value) }
        }
        func tree(_ tags: [String], _ path: [String]) -> [TagRow] {
            store.sorted(tags: tags, by: order).flatMap { tag -> [TagRow] in
                let key = tag.lowercased()
                guard let row = byName[key], !path.contains(key) else { return [] }
                let below = inside[key] ?? []
                return [TagRow(row: row, depth: path.count, hasNested: !below.isEmpty, id: (path + [key]).joined(separator: "\n"))]
                    + (open?.contains(key) == true ? tree(below, path + [key]) : [])
            }
        }
        // (Not having any goes last.)
        return tree(top, []) + rows.filter { $0.value == nil }.map { TagRow(row: $0, depth: 0, hasNested: false, id: $0.id) }
    }
}

/// When notes were edited, the other properties, and anything a saved filter
/// has that isn't laid out elsewhere.
private struct FilterMorePage: View {
    @EnvironmentObject private var store: PhoneStore
    @Binding var terms: FilterTerms
    let others: [String]
    let isLaidOut: (String) -> Bool
    let left: Int?, total: Int

    private static let edited = [("", "Any time")] + FilterText.editedTerms.prefix(2).map { ($0.term, $0.label) }
        + [("@7d", "Last 7 days")] + FilterText.editedTerms.dropFirst(2).map { ($0.term, $0.label) }

    var body: some View {
        let rest = terms.terms.filter { term in
            !isLaidOut(term) && !FilterText.isWords(term) && !Self.edited.contains { $0.0 == term.lowercased() }
                && !others.contains { $0.lowercased() == (FilterText.propertyMatchingAll(term) ?? FilterText.picked(term)?.property) }
        }
        List {
            if !rest.isEmpty {
                Section("Also") {
                    ForEach(rest, id: \.self) { Text(FilterText.label(of: $0)) }
                        .onDelete { places in places.map { rest[$0] }.forEach { terms.remove($0) } }
                }
            }
            Section("Edited") {
                Picker("Edited", selection: edited) {
                    ForEach(Self.edited, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if !others.isEmpty {
                Section("Other properties") {
                    ForEach(others, id: \.self) { name in
                        NavigationLink(value: FolderFilterSheet.Page.values(name)) {
                            LabeledContent(name, value: FilterText.summary(of: terms.values(of: name), matchingAll: terms.matchesAll(of: name), showing: terms.values(of: name).count))
                        }
                    }
                }
            }
        }
        .navigationTitle("Dates and more")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { FilterTitle(title: "Dates and more", isFiltering: !terms.terms.isEmpty, left: left, total: total) } }
    }

    private var edited: Binding<String> {
        Binding(get: { terms.terms.map { $0.lowercased() }.first { term in Self.edited.contains { $0.0 == term } } ?? "" }, set: { chosen in
            terms.terms.removeAll { term in Self.edited.contains { $0.0 == term.lowercased() } }
            if !chosen.isEmpty { terms.add(chosen, tree: store.tagTree) }
        })
    }
}
