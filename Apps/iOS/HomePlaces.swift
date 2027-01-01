import IndexKit
import SwiftUI
import VaultKit

/// Every place, in the order of the Mac's sidebar, a folder unfolding to what's in it: its folders
/// and the filters saved there. Deleted notes are last.
struct AllPlacesScreen: View {
    @EnvironmentObject private var store: PhoneStore
    /// Chooses which are listed.
    let choose: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(store.placeLines) { line in
                    PlaceLink(place: line.place, depth: line.depth, isUnfolded: line.isUnfolded) {
                        withAnimation { store.toggleUnfolded(line.place) }
                    }
                    .contextMenu {
                        PinButton(place: line.place)
                        if line.depth == 0 {
                            Button("Hide from this list", systemImage: "eye.slash") { withAnimation { store.setListed(line.place, false) } }
                        }
                        Button("Choose places", systemImage: "checklist", action: choose)
                    }
                }
                NavigationLink(value: Route.deleted) { PlaceRow(title: "Deleted notes", symbol: "trash", count: store.deletedNotes.count, tint: .red) }
            }
        }
        .pageTitle("All places")
        .countsFilters()
    }
}

/// A place, to open. One with more in it has an arrow of its own, to unfold it.
struct PlaceLink: View {
    @EnvironmentObject private var store: PhoneStore
    @ScaledMetric private var step: CGFloat = 28
    /// The arrow's own width, and the space before it.
    @ScaledMetric(relativeTo: .footnote) private var arrow: CGFloat = 20
    let place: HomePlace
    var depth = 0
    /// Nil if there's nothing to unfold.
    var isUnfolded: Bool?
    var toggle: () -> Void = {}

    var body: some View {
        let (title, symbol) = store.look(of: place)
        // (A tag says it's one, out of its list.)
        let name = if case .tag = place { "#" + title } else { title }
        NavigationLink(value: place.route) {
            HStack(spacing: 0) {
                PlaceRow(title: name, symbol: symbol, count: store.count(in: place))
                if let isUnfolded {
                    Button(action: toggle) {
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color(.tertiaryLabel))
                            .rotationEffect(.degrees(isUnfolded ? -180 : 0))
                            // As much of the row as a finger needs, its arrow in line with the others'.
                            .frame(width: 44, height: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.leading, arrow - 44)
                    .padding(.vertical, -12)
                    .accessibilityLabel(isUnfolded ? "Fold \(title)" : "Unfold \(title)")
                }
            }
            .padding(.leading, CGFloat(depth) * step)
        }
        .navigationLinkIndicatorVisibility(isUnfolded == nil ? .automatic : .hidden)
    }
}

private struct CountsFilters: ViewModifier {
    @EnvironmentObject private var store: PhoneStore
    private struct Key: Equatable {
        var update: Int
        var canFilter: Bool
        var filters: [SidebarSettings.SavedFilter]
        var notes: Int
        var tree: TopicTree
    }

    func body(content: Content) -> some View {
        content.task(id: Key(update: store.indexUpdates, canFilter: store.canFilter, filters: store.savedFilters, notes: store.notes.count, tree: store.tagTree)) {
            await store.countFilters()
        }
    }
}

extension View {
    /// Keeps the count beside each saved filter up to date while it's showing.
    func countsFilters() -> some View { modifier(CountsFilters()) }
}

/// Which places All places lists: a switch for each, on a page of their own.
struct PlacesEditor: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        List {
            Section {
                ForEach(store.allPlaces, id: \.self) { place in
                    Toggle(isOn: Binding(get: { store.isListed(place) }, set: { store.setListed(place, $0) })) { HomePlaceLabel(place: place) }
                }
            } footer: {
                Text("In the order of the Mac’s sidebar. Notes in a folder that’s off are still in All notes and search.")
            }
        }
        .navigationTitle("Places in the list")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HomePlaceLabel: View {
    @EnvironmentObject private var store: PhoneStore
    let place: HomePlace

    var body: some View {
        let (title, symbol) = store.look(of: place)
        Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: symbol).foregroundStyle(Color.accentColor) }
    }
}

/// Home's pins, to put in order, take off, and add to.
struct PinsEditor: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        let shown = store.pins, all = store.allPlaces
        // (The filters listed under a folder too, after the places.)
        let filters = store.savedFilters.map { HomePlace.filter($0.id) }.filter { !all.contains($0) }
        let others = (all.filter { store.isListed($0) || !isHidden($0) } + filters + store.kinds.kinds.map { .kind($0.name) }).filter { !shown.contains($0) }
        List {
            Section {
                ForEach(shown, id: \.self) { HomePlaceLabel(place: $0) }
                    .onMove { offsets, destination in
                        var moved = shown
                        moved.move(fromOffsets: offsets, toOffset: destination)
                        store.setPins(moved, shown: shown)
                    }
                    .onDelete { offsets in
                        var left = shown
                        left.remove(atOffsets: offsets)
                        store.setPins(left, shown: shown)
                    }
            } header: {
                Text("Pinned")
            } footer: {
                Text("To add a tag, a person or a folder inside another, press and hold it, or use the menu on its page. Filters are saved on the Mac.")
            }
            if !others.isEmpty {
                Section("Add") {
                    ForEach(others, id: \.self) { place in
                        Button { withAnimation { store.togglePin(place) } } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .symbolRenderingMode(.multicolor)
                                HomePlaceLabel(place: place)
                            }
                        }
                        .accessibilityLabel("Add \(store.look(of: place).title)")
                    }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Pinned on home")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The templates and attachments folders aren't offered, unless they're listed.
    private func isHidden(_ place: HomePlace) -> Bool {
        if case .folder(let folder) = place { store.hiddenFolders.contains(folder) } else { false }
    }
}

/// Pins a place to home, or takes it off, in an action menu.
struct PinButton: View {
    @EnvironmentObject private var store: PhoneStore
    let place: HomePlace

    var body: some View {
        let isOn = store.isPinned(place)
        Button(isOn ? "Unpin from home" : "Pin to home", systemImage: isOn ? "pin.slash" : "pin") { store.togglePin(place) }
    }
}

extension View {
    /// Pin to home (or Unpin), on a long press.
    func pinMenu(_ place: HomePlace) -> some View { contextMenu { PinButton(place: place) } }
}
