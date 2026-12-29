import SwiftUI
import VaultKit

/// The sidebar's left column: Inbox, the other special places, saved filters and
/// folders, as one list that unfolds. The same AppKit table as the notes beside it:
/// a SwiftUI list here made every frame of the sidebar sliding in or out take twice as
/// long (the window laid it out again each frame), so the slide ran at half speed.
struct PlaceTreeColumn: View {
    @EnvironmentObject private var model: VaultModel

    var body: some View {
        SidebarTable(model: model, content: .places)
    }
}
