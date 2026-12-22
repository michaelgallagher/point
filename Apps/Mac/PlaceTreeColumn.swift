import SwiftUI
import VaultKit

/// The two-column view's left column: Inbox, the other special places, saved filters and
/// folders, as one list that unfolds. The same AppKit table as the one-column sidebar, showing its top level
/// only: a SwiftUI list here made every frame of the sidebar sliding in or out take twice as
/// long (the window laid it out again each frame), so the slide ran at half speed.
struct PlaceTreeColumn: View {
    @EnvironmentObject private var model: VaultModel

    var body: some View {
        SidebarTable(model: model, content: .places)
    }
}

/// A sort menu drawn as a section label's sort label is in one column: the order's name and
/// small up and down arrows, in the label's own type, opening the choices.
struct SortLabel<Value: Hashable>: View {
    let help: String
    @Binding var selection: Value
    let options: [(name: String, value: Value)]

    var body: some View {
        Menu {
            Picker(help, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 2) {
                Text(options.first { $0.value == selection }?.name ?? "")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
    }
}
