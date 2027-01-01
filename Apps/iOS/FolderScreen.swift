import IndexKit
import SwiftUI
import VaultKit

/// A folder: the folders inside it, then its notes. Every note, and Inbox, are just notes.
/// Under the title, a button to filter them. Filtered, it's the notes that fit, for a folder with
/// those inside it, and the button becomes a panel that says so and is hard to miss: a filter
/// stays on until it's cleared, so it may be days old. A filter saved on the Mac is a page of its
/// own: what it finds, and in grey, what it looks for.
struct FolderScreen: View {
    @EnvironmentObject private var store: PhoneStore
    let place: PhoneStore.FilterPlace
    @Environment(\.openFilter) private var openFilter
    @Environment(\.colorScheme) private var colorScheme
    /// The filter the page shows, a moment behind the one set: the panel, and the notes that fit,
    /// come together once they're found. (Nil until the first is.)
    @State private var shown: [String]?
    /// The notes last found to fit.
    @State private var found: Set<Note.ID>?
    /// The index couldn't say.
    @State private var hasFailed = false

    /// What the notes found depend on.
    private struct Key: Equatable {
        var terms: [String]
        var update: Int
        var isReady: Bool
        // What reading the terms takes, which can come after the notes do at launch.
        var properties: Int
        var tree: TopicTree
        var looks: [Note.ID: NoteKinds.ListLook]
    }

    var body: some View {
        let set = store.filter(in: place)
        let saved: SidebarSettings.SavedFilter? = if case .saved(let id) = place { store.savedFilter(id) } else { nil }
        let isSaved = if case .saved = place { true } else { false }
        // (Cleared, there's nothing to wait for.)
        let terms = set.isEmpty ? [] : shown ?? set, isFiltered = !terms.isEmpty
        // (At the top level, home has the folders.)
        let folder: String? = if case .folder(let folder) = place { folder } else { nil }
        let folders = folder.map { store.sorted(folders: store.subfolders(of: $0)) } ?? []
        let all = if let folder, !isFiltered { store.notes(in: folder) } else { store.notesToFilter(in: place) }
        let notes = (isFiltered ? all.filter { found?.contains($0.id) ?? false } : all).sorted(by: store.sort)
        let count = isFiltered && found != nil ? "\(notes.count.formatted()) of \(all.count.formatted())" : nil
        List {
            if let saved {
                Section { description(of: saved, count: found == nil ? nil : notes.count) }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            } else if isFiltered {
                Section { panel(terms, count: count.map { $0 + " notes" }) }
                    .listRowBackground(Color.accentColor)
                    .listRowInsets(EdgeInsets())
            } else {
                if !all.isEmpty {
                    Section { button }
                        .listRowBackground(Color.clear)
                        // As wide as the page, and in from its edge by as much as a card is: the
                        // row's round corner cut the button's off.
                        .listSectionMargins(.horizontal, 0)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listSectionSpacing(0)
                }
                if !folders.isEmpty {
                Section {
                    ForEach(folders, id: \.self) { folder in
                        NavigationLink(value: Route.folder(folder)) { FolderRow(folder: folder) }
                            .pinMenu(.folder(folder))
                    }
                }
                }
            }
            if isFiltered, hasFailed {
                Section {
                    Text(isSaved ? "These notes couldn’t be filtered." : "These notes couldn’t be filtered. Clear the filter to see them all.")
                        .foregroundStyle(.secondary)
                }
            }
            // (Filtered, some may be from the folders inside it, so each says where it is.)
            NoteSections(notes: notes, inFolder: place != .all && (!isFiltered || folders.isEmpty))
            if isFiltered, !isSaved, found != nil, notes.count < all.count { hidden(all.count - notes.count) }
        }
        .pageTitle(isSaved ? saved?.name ?? "Filter" : folder.map(FolderTree.name(of:)) ?? (place == .all ? "All notes" : "Inbox"),
                   note: isSaved ? nil : count.map { "Filtered: " + $0 })
        .overlay {
            if isSaved, saved == nil {
                ContentUnavailableView("No filter", systemImage: "text.page.badge.magnifyingglass", description: Text("It’s been removed on the Mac."))
            } else if isSaved, found?.isEmpty == true {
                ContentUnavailableView("No notes", systemImage: "text.page.badge.magnifyingglass", description: Text("Nothing fits this filter now."))
            }
        }
        .overlay { if !isSaved, !isFiltered, folders.isEmpty, notes.isEmpty { ContentUnavailableView("No notes", systemImage: place == .all ? "doc.text" : "folder") } }
        .task(id: Key(terms: set, update: store.indexUpdates, isReady: store.canFilter, properties: store.propertyNames.count,
                      tree: store.tagTree, looks: !set.isEmpty ? store.listLooks : [:])) {
            guard !set.isEmpty else { return (shown, found, hasFailed) = ([], nil, false) }
            guard store.canFilter, let index = store.searchIndex else { return (shown, found, hasFailed) = (set, nil, store.isReady) }
            let left = await store.filtering(in: place, by: FilterTerms(set)).left(in: index)
            guard !Task.isCancelled else { return }
            // (As the page opens, it's just there. After that, the notes move to make room.)
            withAnimation(shown == nil || shown == set ? nil : .default) {
                shown = set
                hasFailed = left == nil
                found = left.map { Set($0.map(\.id)) }
            }
        }
    }

    /// Pale blue, where the panel's solid. Its row is as tall as a finger needs, and it's at the
    /// top of that, as far from the title as the panel is.
    private var button: some View {
        Button { openFilter() } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").fontWeight(IconWeight.font)
                Text("Filter")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.14), in: .capsule)
            // (As tall as the list makes a row: in one it had to stretch, this would be in the middle.)
            .frame(minHeight: 52, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What a saved filter looks for, and where, and how many it finds.
    private func description(of saved: SidebarSettings.SavedFilter, count: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(FilterText.readout(of: saved.terms) + (saved.folder.map { " · in \(FolderTree.name(of: $0))" } ?? ""))
            Text(count.map { $0 == 1 ? "1 note" : "\($0.formatted()) notes" } ?? " ").monospacedDigit()
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// What's filtered, in words, and how much that leaves: a tap opens the filter. Under it, a
    /// row to take it off. (A cross in the corner looked like it only put the panel away.)
    @ViewBuilder private func panel(_ terms: [String], count: String?) -> some View {
        Button { openFilter() } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Filtered for " + FilterText.readout(of: terms))
                    .font(.subheadline.weight(.semibold))
                Text(count ?? " ")
                    .font(.footnote)
                    .monospacedDigit()
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Changes the filter.")
        .listRowSeparatorTint(.white.opacity(0.35))
        Button { clear() } label: {
            Text("Clear filters")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// At the end of the list, where a missing note is looked for.
    private func hidden(_ count: Int) -> some View {
        Section {
            VStack(spacing: 2) {
                Text(count == 1 ? "1 note currently hidden" : "\(count.formatted()) notes currently hidden")
                    .foregroundStyle(.secondary)
                Button("Clear filters") { clear() }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 34)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        .listSectionSpacing(12)
    }

    private func clear() { withAnimation { store.setFilter([], in: place) } }
}

// MARK: The button

extension EnvironmentValues {
    /// Opens the filter of the page this is in.
    @Entry var openFilter: () -> Void = {}
}

/// The sheet a page's filter button opens.
private struct FilterButton: ViewModifier {
    @EnvironmentObject private var store: PhoneStore
    let place: PhoneStore.FilterPlace
    @State private var isOpen = false

    func body(content: Content) -> some View {
        let terms = store.filter(in: place)
        content
            .environment(\.openFilter) { isOpen = true }
            .sheet(isPresented: $isOpen) { FolderFilterSheet(place: place, terms: terms).environmentObject(store) }
            #if DEBUG
            // `-PhoneFolderFilter "type=Meeting tags=building"` filters the page opened with
            // `-PhoneOpenFolder`; `-PhoneFilterSheet YES` opens its sheet.
            .task {
                if let terms = UserDefaults.standard.string(forKey: "PhoneFolderFilter") { store.setFilter(FilterText.tokens(terms), in: place) }
                if UserDefaults.standard.bool(forKey: "PhoneFilterSheet") {
                    try? await Task.sleep(for: .seconds(2))
                    isOpen = true
                }
            }
            #endif
    }
}

extension View {
    func filterButton(_ place: PhoneStore.FilterPlace) -> some View { modifier(FilterButton(place: place)) }
}
