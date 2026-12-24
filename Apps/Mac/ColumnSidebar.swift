import AppKit
import IndexKit
import SwiftUI
import VaultKit

extension VaultModel {
    /// Whether the sidebar is one column in the new look (see `ColumnLook`).
    var usesColumnLook: Bool { ColumnLook.shared.isOn && browsingStyle == .singleColumn }

    /// Opens the new look's search field, or puts it away.
    func toggleColumnSearch() {
        if filterTools.isSearching { closeColumnSearch() } else { focusSearch() }
    }

    func closeColumnSearch() {
        noteFilter = ""
        withAnimation(.easeInOut(duration: 0.18)) { filterTools.isSearching = false }
    }
}

/// What a row in the new look is told by the table, besides the row.
struct ColumnRowContext: Equatable {
    /// Someone's letter, if they're the first under it.
    var letter: String?
    /// Set apart from the row above.
    var hasGap = false
}

/// A row of the one-column sidebar in the new look, from the model.
struct ColumnRow: View {
    let row: SidebarRow
    let context: ColumnRowContext
    @ObservedObject var model: VaultModel
    let collapsed: Set<SidebarSection>
    let expanded: Set<String>
    let rowWidth: CGFloat
    let isSelected: Bool

    var body: some View {
        content.background {
            // (A person's is drawn by their row, clear of the room above a letter.)
            if isSelected { if case .person = row {} else { ColumnSelection(inWhite: ColumnLook.shared.selectsInWhite) } }
        }
    }

    @ViewBuilder private var content: some View {
        switch row {
        case .place(let place, _, _):
            ColumnPlaceRow(symbol: model.symbol(for: place), hue: hue(of: place), name: name(of: place), count: count(of: place))
        case .header(.unplacedTopics):
            ColumnFoldRow(title: SidebarSection.unplacedTopics.title, count: model.store.unplacedTopics.count, isOpen: !collapsed.contains(.unplacedTopics))
        case .header(let section):
            ColumnHeadingRow(title: section.title, isOpen: !collapsed.contains(section))
        case .dateGroup(let label, _), .count(let label):
            ColumnHeadingRow(title: label)
        case .older(let count, let shown):
            ColumnFoldRow(title: "Older notes", count: count, isOpen: shown)
        case .divider:
            Rectangle().fill(ColumnColors.line).frame(height: 1).padding(.horizontal, ColumnMetrics.edge)
        case .topic(let name, let above):
            ColumnTagRow(name: name, depth: above.count,
                         isOpen: model.store.topicTree.children(of: name).isEmpty ? nil : expanded.contains(VaultModel.expansionKey(topic: name, above: above)),
                         count: model.store.topicCounts[name.lowercased()] ?? 0, isSelected: isSelected)
                .help((above + [name]).joined(separator: " › "))
        case .foundTopic(let name, let also):
            ColumnTagRow(name: name, also: also, depth: model.isFiltering ? nil : 1, count: model.store.topicCounts[name.lowercased()] ?? 0,
                         path: model.store.topicTree.path(to: name), isSelected: isSelected)
        case .person(let name):
            ColumnPersonRow(name: name, letter: context.letter, isSelected: isSelected)
        case .note(let id):
            if let note = model.store.notesByID[id] {
                let isList = model.store.listNoteIDs.contains(id)
                ColumnNoteRow(title: note.title, titleWidth: Self.titleWidth(of: note, isList: isList, rowWidth: rowWidth),
                              isUnread: model.listLook(for: id)?.isUnread == true, isList: isList, isInCloud: !note.isDownloaded, isSelected: isSelected) {
                    SidebarNoteRow.SecondLine(id: id, title: note.title, model: model, filterTools: model.filterTools, isEmphasized: false,
                                              date: Self.dateLabel(of: note, model: model), inColumn: true)
                }
                .help(id)
            }
        case .image(let path):
            if let image = model.store.image(path) { SidebarImageRow(image: image).padding(.horizontal, ColumnMetrics.edge - 8) }
        case .trashed(let trashed):
            ColumnNoteRow(title: trashed.title, titleWidth: ColumnMetrics.titleWidth(rowWidth: rowWidth, marks: 0), isSelected: isSelected) {
                Text(trashed.deleted, format: .relative(presentation: .named))
            }
            .help("Right-click to put it back, or delete it now")
        }
    }

    private func name(of place: SidebarPlace) -> String { place.isTag ? place.shortName : model.title(for: place) }

    /// Counts only where there's something to do: what's in Inbox, and what a saved filter finds.
    /// Searching or looking through values, how many each has.
    private func count(of place: SidebarPlace) -> Int? {
        switch place {
        case .inbox, .saved, .propertyValue, .property, .kind, .tag:
            let count = model.store.sidebarCount(of: place)
            return count > 0 ? count : nil
        default: return nil
        }
    }

    /// A folder's colour is its own at the top, and its folder's inside one.
    private func hue(of place: SidebarPlace) -> ColumnColors.Hue {
        switch place {
        case .inbox: .blue
        case .folder(let path):
            ColumnColors.Hue.forFolders(model.subplaces(of: .allNotes).compactMap { place in
                guard case .folder(let top) = place, place != model.store.peoplePlace else { return nil }
                return top
            })[path.split(separator: "/").first.map(String.init) ?? path] ?? .slate
        default: .slate
        }
    }

    static func titleWidth(of note: Note, isList: Bool, rowWidth: CGFloat) -> CGFloat {
        ColumnMetrics.titleWidth(rowWidth: rowWidth, marks: (isList ? 1 : 0) + (note.isDownloaded ? 0 : 1))
    }

    /// "18 December", under its title; nil with dates off.
    static func dateLabel(of note: Note, model: VaultModel) -> String? {
        guard model.listDateStyle != .off else { return nil }
        let date = model.listDate == .edited ? note.modified : note.created, calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        return calendar.isDate(date, equalTo: Date(), toGranularity: .year)
            ? date.formatted(.dateTime.day().month(.wide)) : date.formatted(.dateTime.day().month(.wide).year())
    }
}

// MARK: Above the list

/// Search and New note, in the window's bar just left of the sidebar button; New note goes
/// where the sidebar's too narrow for both.
struct ColumnBarButtons: View {
    @EnvironmentObject private var model: VaultModel
    @ObservedObject var filterTools: FilterToolsState

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) { search; newNote }
            search
        }
        .padding(.leading, model.windowButtonsInset)
        .padding(.trailing, TopBar.sidebarButtonInset + TopBar.sidebarButtonWidth)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var search: some View {
        BarIcon(symbol: "magnifyingglass", label: "Search", help: "Search here", isSelected: filterTools.isSearching) { model.toggleColumnSearch() }
    }
    private var newNote: some View {
        BarIcon(symbol: "square.and.pencil", label: "New note", help: "New note") { model.createNote() }
    }
}

/// The place's name, large, with the way back before it and what can be done to its list after.
struct ColumnTitle: View {
    @EnvironmentObject private var model: VaultModel
    @ObservedObject var filterTools: FilterToolsState

    var body: some View {
        HStack(spacing: 6) {
            Button { model.goUp() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ColumnColors.blue)
                    // Its symbol on the left edge everything's on, with room around it to click.
                    .frame(width: 24, height: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            .help("Back (⌘↑)")
            Text(model.title(for: model.place))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(ColumnColors.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.leading, -4)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if model.listsArrangedTags { FoldTagsButton() }
            if model.place == .lists {
                BarIcon(symbol: "plus", label: "New list", help: "New list") { model.createList() }
            }
            if model.place == .trash {
                EmptyTrashButton()
            } else if FilterRow.isShown(for: model) {
                BarIcon(symbol: "line.3.horizontal.decrease", label: "Filter", help: filterTools.isShown ? "Hide filters" : "Show filters",
                        tint: model.isFiltering || model.showsOnlyUnread ? ColumnColors.blue : nil, isSelected: filterTools.isShown) {
                    model.setFilterTools(shown: !filterTools.isShown)
                }
            }
        }
        .padding(.leading, ColumnMetrics.edge)
        .padding(.trailing, 12)
        .frame(height: 40)
    }
}

/// The letters beside People.
struct ColumnLetters: View {
    let people: PeopleIndex

    var body: some View {
        LetterScrubber(letters: PeopleIndex.alphabet + (people.letters.last == PeopleIndex.noLetter ? [PeopleIndex.noLetter] : []),
                       used: Set(people.letters)) { ColumnLook.shared.jump?($0) }
            .padding(.vertical, 12)
            .padding(.trailing, 6)
    }
}
