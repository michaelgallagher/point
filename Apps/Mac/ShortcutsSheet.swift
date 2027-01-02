import SwiftUI

/// ⌘/: every keyboard shortcut, grouped, on one page.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var shortcuts = ShortcutStore.shared

    /// What a row's keys are: commands, shown with their shortcuts as set in Settings (the row
    /// is left out if none has one), or keys that aren't a menu command.
    private enum Keys {
        case commands([ShortcutAction])
        case fixed(String)
    }

    /// A group of shortcuts: its name and (keys, what they do).
    private static let groups: [(String, [(Keys, String)])] = [
        ("Notes", [
            (.commands([.newNote]), "New note"),
            (.commands([.newList]), "New list"),
            (.commands([.applyTemplate]), "Insert template"),
            (.commands([.newFolder]), "New folder"),
            (.commands([.copyLink]), "Copy a link to the note"),
            (.commands([.showInFinder]), "Show in Finder"),
        ]),
        ("Finding", [
            (.commands([.findInNote]), "Find in note"),
            (.commands([.findNext, .findPrevious]), "Next, previous match in the note"),
            (.commands([.explorer]), "Search vault: notes, folders, tags and commands (> for only commands; a new name and Return makes that note)"),
            (.fixed("⌘1 … ⌘4"), "In search vault: everything, only notes, folders and tags, only commands"),
            (.commands([.runCommand]), "Run a command: commands only, no notes"),
            (.commands([.searchVault]), "Browse folders: folders, tags and their notes, a level at a time"),
            (.commands([.searchInList]), "Filter the sidebar's list, or put its filters away while typing there"),
            (.fixed("↩ or ↓"), "While filtering: open the first note found and move to the list"),
            (.fixed("⇥"), "While filtering: go to the filters suggested"),
            (.commands([.back, .forward]), "Back, forward"),
            (.commands([.enclosingFolder]), "Enclosing folder"),
        ]),
        ("Tabs and sides", [
            (.commands([.newTab]), "New tab"),
            (.commands([.newTabOnOtherSide]), "New tab on the other side"),
            (.commands([.closeTab]), "Close tab"),
            (.commands([.previousTab, .nextTab]), "Previous, next tab"),
            (.commands([.switchToTab]), "Switch tabs: hold ⌃, tap Tab, let go"),
            (.commands([.tab1, .tab8, .lastTab]), "Tab 1 to 8, last tab"),
            (.commands([.split]), "Split, or merge both sides into tabs"),
            (.commands([.newWindow]), "New window"),
            (.fixed("⌘-click a link"), "Open it in a new tab"),
            (.fixed("⌥⌘-click a link"), "Open it on the other side"),
        ]),
        ("Window", [
            (.commands([.toggleNoteList]), "Show or hide the sidebar"),
            (.commands([.showProperties]), "Show or fold properties"),
            (.commands([.showMarkdown]), "Show Markdown"),
            (.commands([.showInvisibles]), "Show invisible characters"),
            (.commands([.readerMode]), "Read a clip, or edit it"),
            (.commands([.biggerText, .smallerText, .actualSize]), "Bigger, smaller, actual size text"),
            (.commands([.reloadNotes]), "Reload notes"),
            (.commands([.keyboardShortcuts]), "This list"),
        ]),
        ("Formatting", [
            (.commands([.formatMenu]), "Formatting menu: type to find a style, Return to apply it"),
            (.commands([.bold, .italic, .highlight]), "Bold, italic, highlight"),
            (.commands([.strikethrough]), "Strikethrough"),
            (.commands([.inlineCode]), "Inline code"),
            (.commands([.blockQuote]), "Block quote"),
            (.commands([.bodyText, .heading1, .heading6]), "Body text, headings 1 to 6"),
            (.commands([.bulletList]), "Bulleted list"),
            (.commands([.numberedList]), "Numbered list"),
            (.commands([.checklist]), "Checklist"),
            (.commands([.highlightOrange, .highlightRed]), "Highlight a list item orange, red (the rest under Format › Highlight List Item)"),
            (.commands([.addLink]), "Add link"),
            (.commands([.insertTable]), "Insert table"),
            (.commands([.insertList]), "Insert list"),
        ]),
        ("Editing", [
            (.commands([.indent, .outdent]), "Indent, outdent"),
            (.commands([.moveLineUp, .moveLineDown]), "Move line up, down"),
            (.commands([.joinLines]), "Join lines: the selection into paragraphs, or this line to the next"),
            (.commands([.fold, .unfold]), "Fold, unfold the list item or heading"),
            (.fixed("⌘X"), "With nothing selected: cut the line"),
            (.fixed("⌘-click a bullet"), "Highlight the list item, from its colours"),
            (.fixed("⌥-click"), "Add a cursor"),
            (.commands([.addCursorAbove, .addCursorBelow]), "Add a cursor above, below"),
            (.commands([.addNextMatch]), "Select the word, then add the next match"),
            (.fixed("Esc"), "Back to one cursor"),
        ]),
        ("Tables", [
            (.fixed("⇥, ⇧⇥"), "Next cell (adding a row after the last), previous cell"),
            (.fixed("↩"), "Cell below (adding a row after the last; on an empty last row, leave the table)"),
            (.fixed("Right-click"), "Insert or delete rows and columns, align a column"),
        ]),
    ]

    /// A row's keys as shown, or nil to leave it out.
    private func label(_ keys: Keys) -> String? {
        switch keys {
        case .fixed(let text): return text
        case .commands(let actions):
            let labels = actions.compactMap { shortcuts.label(for: $0) }
            guard !labels.isEmpty else { return nil }
            // Body text, then headings 1 to 6: "⌥⌘0  ⌘1 … ⌘6".
            if actions == [.bodyText, .heading1, .heading6], labels.count == 3 { return "\(labels[0])  \(labels[1]) … \(labels[2])" }
            // Tabs 1 to 8, then the last: "⌥⌘1 … ⌥⌘8  ⌥⌘9".
            if actions == [.tab1, .tab8, .lastTab], labels.count == 3 { return "\(labels[0]) … \(labels[1])  \(labels[2])" }
            return labels.joined(separator: "  ")
        }
    }

    /// Settings › Shortcuts changes them.
    private let footnote = "Change any of these in Settings, under Shortcuts."

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Keyboard shortcuts")
                .font(.title2.weight(.semibold))
            HStack(alignment: .top, spacing: 36) {
                column(Self.groups.prefix(3))
                column(Self.groups.dropFirst(3))
            }
            HStack {
                Text(footnote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 760)
    }

    private func column(_ groups: ArraySlice<(String, [(Keys, String)])>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(groups, id: \.0) { name, rows in
                VStack(alignment: .leading, spacing: 6) {
                    Text(name)
                        .font(.headline)
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                        ForEach(rows.compactMap { row in label(row.0).map { ($0, row.1) } }, id: \.1) { keys, action in
                            GridRow {
                                Text(keys)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .gridColumnAlignment(.trailing)
                                Text(action)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
