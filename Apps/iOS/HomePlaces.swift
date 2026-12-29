import SwiftUI
import VaultKit

/// Home's tiles: the places chosen for it, two across, or one at the largest text sizes.
struct HomeTiles: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric private var iconWidth: CGFloat = 26
    let places: [HomePlace]
    let open: (HomePlace) -> Void
    let edit: () -> Void

    var body: some View {
        // (Not a lazy grid: in a list's row, that left tiles undrawn at launch.)
        let across = typeSize.isAccessibilitySize ? 1 : 2
        VStack(spacing: 8) {
            ForEach(Array(stride(from: 0, to: places.count, by: across)), id: \.self) { start in
                HStack(spacing: 8) {
                    ForEach(places[start..<min(start + across, places.count)], id: \.self, content: tile)
                    // An odd one is as wide as the others.
                    if start + across > places.count { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tile(_ place: HomePlace) -> some View {
        let (title, symbol) = store.look(of: place), shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        // (A menu that opens the place when tapped, not a button with a context menu: a list gives
        // a row one of those, whichever of the tiles in it is held.)
        return Menu {
            HomePlaceButton(place: place)
            Button("Edit places on home", systemImage: "arrow.up.arrow.down", action: edit)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: iconWidth)
                // (A long tag's name goes on to a second line.)
                Text(title).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 52, maxHeight: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: shape)
            .contentShape(shape)
        }
        primaryAction: { open(place) }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
    }
}

/// What home shows: a switch for each place it can list, and its tiles, on a page of their own.
struct HomePlacesEditor: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        List {
            Section {
                NavigationLink { HomeTilesEditor() } label: { LabeledContent("Tiles", value: "\(store.homePlaces.count)") }
            } footer: {
                Text("Large buttons at the top of home.")
            }
            Section {
                ForEach(store.allPlaces, id: \.self) { place in
                    Toggle(isOn: Binding(get: { store.isListed(place) }, set: { store.setListed(place, $0) })) { HomePlaceLabel(place: place) }
                }
            } header: {
                Text("Places")
            } footer: {
                Text("In the order of the Mac’s sidebar. Notes in a folder that’s off are still in All notes and search.")
            }
        }
        .navigationTitle("Places on home")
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

/// Home's tiles, to put in order, take off, and add to.
private struct HomeTilesEditor: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        let shown = store.homePlaces
        let others = (store.allPlaces.filter { store.isListed($0) || !isHidden($0) } + store.kinds.kinds.map { .kind($0.name) }).filter { !shown.contains($0) }
        List {
            Section {
                ForEach(shown, id: \.self) { HomePlaceLabel(place: $0) }
                    .onMove { offsets, destination in
                        var moved = shown
                        moved.move(fromOffsets: offsets, toOffset: destination)
                        store.setHomePlaces(moved, shown: shown)
                    }
                    .onDelete { offsets in
                        var left = shown
                        left.remove(atOffsets: offsets)
                        store.setHomePlaces(left, shown: shown)
                    }
            } header: {
                Text("Tiles")
            } footer: {
                Text("To add a tag, a person or a folder inside another, press and hold it, or use the menu on its page.")
            }
            if !others.isEmpty {
                Section("Add") {
                    ForEach(others, id: \.self) { place in
                        Button { withAnimation { store.toggleHomePlace(place) } } label: {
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
        .navigationTitle("Tiles")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The templates and attachments folders aren't offered, unless they're listed.
    private func isHidden(_ place: HomePlace) -> Bool {
        if case .folder(let folder) = place { store.hiddenFolders.contains(folder) } else { false }
    }
}

/// Adds a place to home's tiles, or takes it off, in an action menu.
struct HomePlaceButton: View {
    @EnvironmentObject private var store: PhoneStore
    let place: HomePlace

    var body: some View {
        let isOn = store.isOnHome(place)
        Button(isOn ? "Remove tile from home" : "Add tile to home", systemImage: isOn ? "minus.circle" : "plus.circle") { store.toggleHomePlace(place) }
    }
}

extension View {
    /// Add tile to home (or Remove), on a long press.
    func homePlaceMenu(_ place: HomePlace) -> some View { contextMenu { HomePlaceButton(place: place) } }
}
