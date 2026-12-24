import AppKit
import SwiftUI

extension PaletteCommand {
    /// The menu command this is, if its shortcut can be changed (⌘↩ on it): found by name, or
    /// by what it's learned under for one named for what it'll do now.
    var binding: ShortcutAction? { Self.bindings[key] ?? Self.bindings[key.replacingOccurrences(of: "'", with: "’")] }

    /// Its shortcut as it is now, however it's been changed.
    @MainActor var shownShortcut: String? { binding.map { ShortcutStore.shared.label(for: $0) } ?? shortcut }

    /// Whether it asks for something more, in the palette.
    var asksMore: Bool { ["Move Note…", "Apply Template…", "Switch to Tab…", "Browse Folders"].contains(name) }

    private static let bindings: [String: ShortcutAction] = {
        // The colours' names alone ("Purple") say too little to be commands here.
        let named = ShortcutAction.allCases.filter { $0.highlightColour == nil }.map { ($0.title, $0) }
        var bindings = Dictionary(named, uniquingKeysWith: { first, _ in first })
        bindings.merge([
            "note list": .toggleNoteList, "markdown": .showMarkdown, "invisibles": .showInvisibles, "split": .split,
            "bookmark": .toggleBookmark, "read": .toggleRead, "Move Note…": .moveToFolder, "Move Note to Trash": .moveToTrash,
            "Move Tab to New Split": .moveTabToOtherSide,
        ]) { $1 }
        return bindings
    }()
}

/// Change Keybinding, in the palette: the next keys pressed become a command's shortcut.
/// Escape leaves it as it was; Delete removes it.
struct PaletteKeyRecorder: View {
    let action: ShortcutAction
    /// Done, with what else changed, if anything did (a shortcut taken from another command).
    let done: (String?) -> Void
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @State private var monitor: Any?
    @State private var needsModifier = false

    var body: some View {
        VStack(spacing: 6) {
            Text(shortcuts.label(for: action) ?? "None")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Press the new keys for \(action.title.replacingOccurrences(of: "…", with: ""))")
            Text(needsModifier ? "A shortcut needs ⌘ or ⌃" : "Delete removes it, Escape leaves it")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .onAppear(perform: record)
        .onDisappear(perform: stop)
    }

    /// Takes the next keys pressed, before the menus (or the field) can.
    private func record() {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            if event.keyCode == 53 {
                done(nil)
            } else if plain, event.keyCode == 51 || event.keyCode == 117 {
                shortcuts.set(nil, for: action)
                done(nil)
            } else if let shortcut = Shortcut(event: event) {
                let displaced = shortcuts.set(shortcut, for: action)
                done(displaced.map { "\(shortcut.label) was \($0.title), which now has none" })
            } else {
                needsModifier = true
            }
            return nil
        }
    }

    private func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }
}

/// Along the palette's foot, quietly: what the keys do to the row highlighted.
struct PaletteFooter: View {
    struct Hint: Identifiable {
        let name: String
        let key: String
        var isOff = false
        let action: () -> Void
        var id: String { name }
    }

    /// Something to say instead, once (a shortcut taken from another command).
    var notice: String?
    let hints: [Hint]

    var body: some View {
        HStack(spacing: 14) {
            if let notice { Text(notice).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 0)
            ForEach(hints) { hint in
                Button(action: hint.action) {
                    HStack(spacing: 5) {
                        Text(hint.name)
                        Text(hint.key)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .frame(height: 16)
                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(hint.isOff)
                .opacity(hint.isOff ? 0.45 : 1)
                .fixedSize()
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 30)
    }
}

/// What the floating palette is narrowed to, at the end of its field: a menu, with the ⌘
/// numbers that do the same.
struct PaletteScopeMenu: View {
    let scope: PaletteScope
    let choose: (PaletteScope) -> Void

    var body: some View {
        Menu {
            ForEach(PaletteScope.allCases, id: \.self) { each in
                Button { choose(each) } label: { Text("\(each.title)  ⌘\(each.rawValue)") }
            }
        } label: {
            Text(scope.title).font(.system(size: 11))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(scope == .all ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
        .help("Narrow to notes (⌘2), folders (⌘3) or commands (⌘4)")
    }
}
