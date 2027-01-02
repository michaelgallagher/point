import AppKit
import SwiftUI

/// Settings › Shortcuts: every menu command, by menu, with its shortcut, to change. Click a
/// shortcut and press the new keys; Escape leaves it as it was, Delete removes it.
struct ShortcutSettings: View {
    @ObservedObject private var shortcuts = ShortcutStore.shared
    /// The command whose shortcut is being recorded.
    @State private var recording: ShortcutAction?
    /// What the last change did besides (a shortcut moved from another command).
    @State private var notice: String?
    /// What's looked for: words of a command's name, its menu, or its keys.
    @State private var search = ""

    private var found: [ShortcutAction] {
        let typed = search.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return ShortcutAction.allCases }
        return ShortcutAction.allCases.filter { action in
            // (The one being changed stays in view, whatever its keys become.)
            action == recording || Self.matches(typed, title: action.title, menu: action.menu, keys: shortcuts.label(for: action))
        }
    }

    /// Every word typed starts a word of the command's name or menu, or what's typed is in its
    /// keys: as symbols (⇧⌘C) or in words (shift command c), in any order.
    static func matches(_ typed: String, title: String, menu: String, keys: String?) -> Bool {
        let words = typed.lowercased().split { $0 == " " || $0 == "+" }.map(String.init)
        let names = (title + " " + menu).lowercased().split { !$0.isLetter && !$0.isNumber }
        if words.allSatisfy({ word in names.contains { $0.hasPrefix(word) } }) { return true }
        guard let keys = keys?.lowercased() else { return false }
        let symbols = ["command": "⌘", "cmd": "⌘", "shift": "⇧", "option": "⌥", "alt": "⌥", "opt": "⌥", "control": "⌃", "ctrl": "⌃"]
        let parts = words.map { symbols[$0] ?? $0 }
        guard parts.contains(where: { part in part.contains { "⌘⇧⌥⌃".contains($0) } }) else { return keys == typed.lowercased() }
        return parts.joined().allSatisfy(keys.contains)
    }

    var body: some View {
        let found = found
        Form {
            Section {
                TextField("Search", text: $search, prompt: Text("Search by name or keys"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                HStack {
                    Text("Click a shortcut and press the keys for it. Escape leaves it as it was; Delete removes it.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore defaults") {
                        shortcuts.resetAll()
                        notice = nil
                    }
                    .disabled(shortcuts.changes.isEmpty)
                }
                if let notice {
                    Label(notice, systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            if found.isEmpty {
                Text("No commands found.")
                    .foregroundStyle(.secondary)
            }
            ForEach(ShortcutAction.menus.filter { menu in found.contains { $0.menu == menu } }, id: \.self) { menu in
                Section(menu == "Highlight List Item" ? "Format › Highlight List Item" : menu) {
                    ForEach(found.filter { $0.menu == menu }) { action in
                        LabeledContent(action.title) {
                            HStack(spacing: 8) {
                                Button {
                                    shortcuts.reset(action)
                                    notice = nil
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                }
                                .buttonStyle(.borderless)
                                .help("Back to \(action.defaultShortcut?.label ?? "none")")
                                .opacity(shortcuts.isChanged(action) ? 1 : 0)
                                .disabled(!shortcuts.isChanged(action))
                                ShortcutRecorder(action: action, recording: $recording, notice: $notice)
                            }
                        }
                    }
                }
            }
        }
        .onDisappear { recording = nil }
    }
}

/// A command's shortcut, as a button; clicked, it records the next keys pressed.
private struct ShortcutRecorder: View {
    let action: ShortcutAction
    @Binding var recording: ShortcutAction?
    @Binding var notice: String?
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @State private var monitor: Any?

    private var isRecording: Bool { recording == action }

    var body: some View {
        Button {
            recording = isRecording ? nil : action
        } label: {
            Text(isRecording ? "Type a shortcut…" : shortcuts.label(for: action) ?? "None")
                .monospacedDigit()
                .foregroundStyle(isRecording ? Color.accentColor : shortcuts.label(for: action) == nil ? .secondary : .primary)
                .frame(width: 104)
        }
        .onChange(of: isRecording) { _, recording in
            if recording { startRecording() } else { stopRecording() }
        }
        // A row can leave the screen while the form scrolls: recording ends with it.
        .onDisappear {
            stopRecording()
            if isRecording { recording = nil }
        }
    }

    /// Takes the next key pressed, before the menus (or anything else) can.
    private func startRecording() {
        stopRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            if event.keyCode == 53 { // Escape
                recording = nil
            } else if plain, event.keyCode == 51 || event.keyCode == 117 { // Delete, Forward Delete
                shortcuts.set(nil, for: action)
                notice = nil
                recording = nil
            } else if let shortcut = Shortcut(event: event) {
                if let displaced = shortcuts.set(shortcut, for: action) {
                    notice = "\(shortcut.label) was used by \(displaced.title), which now has none."
                } else {
                    notice = nil
                }
                recording = nil
            } else {
                NSSound.beep() // A shortcut needs ⌘ or ⌃.
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
