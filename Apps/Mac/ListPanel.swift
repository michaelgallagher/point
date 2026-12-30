import AppKit
import EditorKit
import IndexKit
import MarkdownKit
import SwiftUI
import VaultKit

/// Under a list note's properties: what the list takes in (folders, tags, conditions), how
/// it's sorted and what it shows, each changed with a menu, then the notes it finds, as a
/// table. It's all kept in the note's `list-` properties (see `ListDefinition`), so the list
/// reads the same in Obsidian, as properties.
struct ListPanel: View {
    let list: ListDefinition
    @ObservedObject var session: EditorSession
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let paneID: VaultModel.NotePane.ID

    /// How many rows show, before "Show more": a list of thousands mustn't slow the note.
    @State private var shownCount = Self.firstRows
    private static let firstRows = 50
    /// What it found before its list changed, shown until what the changed one finds is known.
    @State private var lastIDs: [Note.ID]?
    /// How far the bar and heading row are held down, in sight, as the note scrolls.
    @StateObject private var stick = ListStick()
    @Environment(\.pixelLength) private var pixelLength

    /// The height and corners of the shade on the bar's buttons and the table's headings: 24
    /// points, as a menu's row is, clear of the lines above and below it in a bar of 32.
    @MainActor static func barShadeHeight(fontSize: CGFloat) -> CGFloat {
        (fontSize * (LightLook.now.listBarsLikeTop ? 24 / PaneTab.fontSize : 2)).rounded()
    }
    @MainActor static var barShadeCorner: CGFloat { menuCorner(6) }

    /// The size of the bar's text and the table's headings: the callout size, scaled with the
    /// note's text by ⌘+ and ⌘−.
    static func barFontSize(scale: Double) -> CGFloat {
        ((LightLook.now.listBarsLikeTop ? PaneTab.fontSize : NSFont.preferredFont(forTextStyle: .callout).pointSize) * CGFloat(scale)).rounded()
    }

    var body: some View {
        let found = store.noteIDs(matching: list.query)
        let ids = found ?? lastIDs
        let fontSize = (CGFloat(store.noteTypography.bodySize) * CGFloat(model.textScale)).rounded()
        let barFontSize = Self.barFontSize(scale: model.textScale)
        let metrics = ListTable.Metrics.page(fontSize: fontSize, headingSize: barFontSize)
        VStack(alignment: .leading, spacing: 0) {
            // What it lists, in line with the title and the text.
            ListFilters(list: list, listID: session.note.id, model: model, store: store, write: write, page: .init(part: .summary))
                .padding(.leading, Self.textInset)
                .frame(maxWidth: store.textColumnWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Self.margin)
            // Its bar (count, order, columns, New), then the table, both across the pane's
            // whole width, the table's last column widened to fill it.
            VStack(alignment: .leading, spacing: 0) {
                // Held in sight as the note scrolls, over the rows, until they're past.
                StuckBar(stick: stick) {
                    ListFilters(list: list, listID: session.note.id, model: model, store: store, write: write,
                                page: .init(part: .bar, count: ids?.count, barHeight: metrics.headerHeight, fontSize: barFontSize,
                                            newNote: (ListNewNote(list: list, kinds: store.kinds).buttonTitle, { model.createNote(for: list) })))
                }
                .zIndex(1)
                if let ids {
                    ListResults(list: list, listID: session.note.id, ids: ids, limit: shownCount, moreLabel: "Show \(min(ids.count - shownCount, 200)) more",
                                more: { shownCount += 200 }, model: model, store: store, paneID: paneID, write: write,
                                showsCount: false, pageFontSize: fontSize, pageHeadingSize: barFontSize, stick: stick)
                } else {
                    Text("Finding notes…")
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 24)
                        .padding(.leading, ListTable.edgeInset)
                }
            }
            .background(ListStickAnchor(stick: stick, gap: ListFilters.barGap,
                                        reserved: ListFilters.barGap + metrics.headerHeight + pixelLength + metrics.headerHeight
                                            + ((ids?.count ?? 0) > shownCount ? ListResults.moreHeight : 0)))
            // What's above it came, went or changed height, which the anchor isn't told of.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(NoteHeaderHost.space)).minY } action: { _ in stick.moved() }
        }
        .font(.callout)
        // Further from the note's properties than its filters are from its table.
        .padding(.top, 22)
        .padding(.bottom, 10)
        .onChange(of: list.query) { shownCount = Self.firstRows }
        .onChange(of: found) { _, found in
            if let found { lastIDs = found }
        }
    }

    /// The bar, moved down by how far the note has scrolled it under its bars: only this
    /// redraws as the note scrolls, not the list.
    struct StuckBar<Content: View>: View {
        @ObservedObject var stick: ListStick
        @ViewBuilder let content: Content

        var body: some View {
            content.offset(y: stick.offset)
        }
    }

    /// The room at the pane's sides, and how far the note's text is in from its column.
    static let margin: CGFloat = 28, textInset: CGFloat = 5

    private func write(_ changed: ListDefinition) {
        session.writeList(changed)
    }
}

// MARK: What it takes in

/// The list's choices as a line of buttons, "In Sources", "Tagged #reading", "format is
/// Book", "Add filter" (wrapping as they need), then its order and columns on a line under them.
struct ListFilters: View {
    let list: ListDefinition
    /// The list's note, or a `list` block's ID (see `ListBlockEmbed.listID`): which list a
    /// list just made is.
    let listID: Note.ID
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let write: (ListDefinition) -> Void
    /// Writes the list's notes into the note as a table, in its place: a `list` block's.
    var convertToTable: (() -> Void)? = nil
    /// A list note's own list: what it lists on one line, then a bar with its count, order,
    /// columns and a New button, set off by rules. Without it, as in a `list` block: its
    /// filters as tokens that wrap, and its menus under them.
    var page: Page? = nil
    @Environment(\.pixelLength) private var pixelLength

    struct Page {
        /// Which part it draws: what it lists, or the bar over the table.
        enum Part { case summary, bar }
        var part: Part
        /// How many notes it finds, once known.
        var count: Int? = nil
        /// The bar's height: the table's heading row's, to match it.
        var barHeight: CGFloat = 0
        /// The bar's text size, scaled with the note's text (see `ListPanel.barFontSize`).
        var fontSize: CGFloat = 12
        /// The New button's name ("New book") and what it does; nil for no button.
        var newNote: (title: String, make: () -> Void)? = ("New note", {})
        /// What it's a table of ("Tagged"), before the count, where a page has more than one.
        var heading: String? = nil
        /// Columns of the page's own, to show and sort by with the note facts.
        var ownColumns: [String] = []
    }
    /// The filters window, while it's open: with a new condition to fill in, or not.
    @State private var sheet: SheetTarget?
    /// The properties the list's notes use, most used first, once the index has said: what its
    /// sort and columns menus offer first.
    @State private var usedProperties: [String]?

    enum SheetTarget: String, Identifiable {
        case add, edit
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            switch page?.part {
            case .summary: summaryLine
            case .bar: page.map(bar)
            case nil: flowHeader
            }
        }
        .task(id: UsedPropertiesKey(query: list.query, generation: store.indexGeneration)) {
            // For the sort and columns menus: not in what it lists.
            guard page?.part != .summary else { return }
            usedProperties = await store.propertyNames(matching: list.query)
        }
        // A list just made opens its filters, to say what it lists.
        .onAppear {
            guard page?.part != .bar, model.listOpeningFilters == listID else { return }
            model.listOpeningFilters = nil
            DispatchQueue.main.async { sheet = .add }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .pointOpenListFilter)) { notification in
            guard page?.part != .bar else { return }
            sheet = (notification.userInfo?["target"] as? String) == "new" ? .add : .edit
        }
        #endif
        .sheet(item: $sheet) { _ in
            ListFiltersSheet(store: store, list: list) { changed in
                sheet = nil
                if let changed { write(changed) }
            }
        }
    }

    // MARK: A list note's header

    /// The bar: the count, then the order, columns and New, in from its ends as the table's
    /// text is from its rows', over a line across it a touch darker than the table's; a
    /// fixed height, matching the table's heading row.
    private func bar(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // No line over it, only a line's room: held, it's under the one at the foot of the
            // window's bars. (Two tables on a page had an empty band ruled off between them.)
            Color.clear.frame(height: pixelLength)
            HStack(spacing: Self.barButtonGap) {
                let count = page.count.map { $0 == 1 ? "1 note" : "\($0.formatted()) notes" } ?? " "
                Text(page.heading.map { "\($0): \(count)" } ?? count)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(page.heading == nil ? [] : .isHeader)
                    .lineLimit(1)
                    .fixedSize()
                    // In line with the table's text; the buttons' text is in by their padding.
                    .padding(.leading, BarTextButtonStyle.padding)
                Spacer(minLength: 12)
                sortMenu(short: true)
                columnsMenu
                if let newNote = page.newNote {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1, height: (page.fontSize * 4 / 3).rounded())
                        .padding(.horizontal, Self.barButtonGap + 2)
                    Button(action: newNote.make) {
                        Self.barLabel(newNote.title, systemImage: "plus", fontSize: page.fontSize)
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(BarTextButtonStyle(fontSize: page.fontSize, tint: .accentColor))
                    .fixedSize()
                    .help(page.heading == nil ? "Make a note that's in this list: in its folder, of its type, with the values it asks for" : "Make a note with this tag")
                }
            }
            .font(.system(size: page.fontSize))
            // The count's and New's text in line with the table's first and last columns'.
            .padding(.horizontal, ListTable.edgeInset - BarTextButtonStyle.padding)
            // A row's height takes in the line at its foot; so does the bar's.
            .frame(height: page.barHeight - pixelLength)
            Rectangle().fill(Color(nsColor: ListTable.boundLineColor)).frame(height: pixelLength)
        }
        // Clear: held down over the rows as the note scrolls, it's drawn over the table's blur
        // (`ListBackdrop`), as the note's bars are over the text.
        .padding(.top, Self.barGap)
    }

    /// The room between the bar's buttons: their shading nearly meets, their text is apart.
    static let barButtonGap: CGFloat = 2

    /// A bar button's face: its symbol, then its name, a set gap apart, the symbol a little
    /// smaller than the text, as the sidebar's are.
    static func barLabel(_ title: String, systemImage: String, fontSize: CGFloat) -> some View {
        HStack(spacing: (fontSize * 0.4).rounded()) {
            Image(systemName: systemImage)
                .font(.system(size: (fontSize * 0.9).rounded(), weight: .medium))
            Text(title)
                .lineLimit(1)
        }
        .fixedSize()
    }

    /// What it lists: "All of" (click for any), then its folders, tags and conditions as
    /// tokens, then Edit filters as the last of them, all onto more lines when there are many.
    private var summaryLine: some View {
        let tokens = list.folders.count + list.tags.count + list.conditions.count
        return ListFlow(spacing: 6) {
            if tokens == 0 {
                Text("Every note in the vault")
                    .foregroundStyle(.secondary)
                    .frame(height: Self.tokenLine)
            } else if tokens > 1 {
                Button(list.matchesAny ? "Any of" : "All of") {
                    var changed = list; changed.matchesAny.toggle(); write(changed)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .pointingHand()
                .frame(height: Self.tokenLine)
                .help(list.matchesAny ? "Notes meeting any of these: click for all" : "Notes meeting all of these: click for any")
            }
            tokenChips
            AddFilterButton(title: tokens == 0 ? "Add filter" : "Edit filters",
                            systemImage: tokens == 0 ? "plus" : "line.3.horizontal.decrease") {
                sheet = tokens == 0 ? .add : .edit
            }
            .frame(height: Self.tokenLine)
        }
    }

    /// The list's folders, tags and conditions, each a token: a click opens the filters, its ×
    /// takes it away.
    @ViewBuilder private var tokenChips: some View {
        ForEach(Array(list.folders.enumerated()), id: \.offset) { index, folder in
            ChipLabel(text: "In \(folder.isEmpty ? "the vault" : folder)", systemImage: "folder", open: { sheet = .edit }) {
                var changed = list; changed.folders.remove(at: index); write(changed)
            }
        }
        ForEach(Array(list.tags.enumerated()), id: \.offset) { index, tag in
            ChipLabel(text: "Tagged #\(tag)", systemImage: "tag", open: { sheet = .edit }) {
                var changed = list; changed.tags.remove(at: index); write(changed)
            }
        }
        ForEach(Array(list.conditions.enumerated()), id: \.offset) { index, condition in
            ChipLabel(text: shown(condition), systemImage: store.listSymbol(of: subject(of: condition)), open: { sheet = .edit }) {
                var changed = list; changed.conditions.remove(at: index); write(changed)
            }
        }
    }

    /// A token's height (a bar button's, at the callout size), and the room between the
    /// tokens and the bar.
    static let tokenHeight: CGFloat = (tokenFontSize * 2).rounded(), barGap: CGFloat = 12
    /// A line of tokens: no taller than they are, so lines are evenly apart (see `FilterChip.lineSpacing`).
    static var tokenLine: CGFloat { LightLook.now.isOneShape ? FilterChip.height : tokenHeight }
    /// The tokens' text size: the callout size they're drawn in.
    static var tokenFontSize: CGFloat { NSFont.preferredFont(forTextStyle: .callout).pointSize }

    // MARK: A `list` block's header

    private var flowHeader: some View {
        VStack(alignment: .leading, spacing: Self.lineGap) {
            ListFlow(spacing: 6) {
                ForEach(Array(list.folders.enumerated()), id: \.offset) { index, folder in
                    ChipLabel(text: "In \(folder.isEmpty ? "the vault" : folder)", systemImage: "folder", open: { sheet = .edit }) {
                        var changed = list; changed.folders.remove(at: index); write(changed)
                    }
                }
                ForEach(Array(list.tags.enumerated()), id: \.offset) { index, tag in
                    ChipLabel(text: "Tagged #\(tag)", systemImage: "tag", open: { sheet = .edit }) {
                        var changed = list; changed.tags.remove(at: index); write(changed)
                    }
                }
                ForEach(Array(list.conditions.enumerated()), id: \.offset) { index, condition in
                    if index > 0 {
                        // "and" or "or" between conditions: click to change which.
                        Button(list.matchesAny ? "or" : "and") {
                            var changed = list; changed.matchesAny.toggle(); write(changed)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .pointingHand()
                        .help(list.matchesAny ? "Notes meeting any of these: click for all" : "Notes meeting all of these: click for any")
                    }
                    ChipLabel(text: shown(condition), systemImage: store.listSymbol(of: subject(of: condition)),
                              open: { sheet = .edit }) {
                        var changed = list; changed.conditions.remove(at: index); write(changed)
                    }
                }
                AddFilterButton { sheet = .add }
            }
            HStack(spacing: 14) {
                sortMenu(short: false)
                columnsMenu
                if let convertToTable {
                    Button(action: convertToTable) {
                        Label("Convert to table", systemImage: "doc.text")
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Write these notes into the note as a table, in the list's place")
                }
            }
            .frame(height: Self.menusHeight)
        }
    }

    private struct UsedPropertiesKey: Equatable {
        let query: NoteQuery
        let generation: Int
    }

    /// The room between the filters and the line of menus under them, and that line's height.
    static let lineGap: CGFloat = 6, menusHeight: CGFloat = 20

    private func subject(of condition: ListCondition) -> ListFilterSubject {
        ListFilterRow(condition: condition).subject
    }

    /// A condition as its token reads: in the window's words ("read has no value").
    private func shown(_ condition: ListCondition) -> String {
        store.listVocabulary.reading(condition)
    }

    /// The order: the note facts, then the properties worth sorting by (see
    /// `propertyChoices`), with the rest of the list's notes' properties under More
    /// properties, then which way.
    /// `short`: labelled with what it's sorted by alone ("Date edited", its arrow saying which
    /// way), as in a list note's bar; else "Sorted by date edited".
    private func sortMenu(short: Bool) -> some View {
        let current = list.sort.first ?? NoteQuery.Sort(.modified, descending: true)
        // The property it's sorted by stays in sight, though no column shows it.
        let sortedBy: [String] = if case .property(let name) = current.key { [name] } else { [] }
        let choices = propertyChoices(including: sortedBy, restFromVault: false)
        return Menu {
            ForEach(["title"] + (page?.ownColumns ?? []) + ["date edited", "date created"], id: \.self) { name in sortChoice(name, current: current) }
            if !choices.top.isEmpty {
                Divider()
                ForEach(choices.top, id: \.self) { name in sortChoice(name, current: current) }
            }
            if !choices.rest.isEmpty {
                Menu("More properties") {
                    ForEach(choices.rest, id: \.self) { name in sortChoice(name, current: current) }
                }
            }
            Divider()
            ForEach([false, true], id: \.self) { descending in
                Button {
                    var changed = list; changed.sort = [NoteQuery.Sort(current.key, descending: descending)]; write(changed)
                } label: {
                    let name = descending ? "Descending" : "Ascending"
                    if current.descending == descending { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            let symbol = current.descending ? "arrow.down" : "arrow.up"
            if let page, page.part == .bar {
                Self.barLabel(ListTable.heading(Self.name(of: current.key)), systemImage: symbol, fontSize: page.fontSize)
            } else {
                Label(short ? ListTable.heading(Self.name(of: current.key)) : "Sorted by \(Self.name(of: current.key))", systemImage: symbol)
                    .foregroundStyle(.secondary)
            }
        }
        .help("Sort")
        .modifier(MenuLook(barFontSize: page?.part == .bar ? page?.fontSize : nil))
    }

    /// The order and columns menus: in a list note's bar, as its other buttons, in the bar's
    /// text size (which an AppKit borderless menu ignores); elsewhere, borderless.
    private struct MenuLook: ViewModifier {
        /// The bar's text size, in a list note's bar.
        let barFontSize: CGFloat?
        func body(content: Content) -> some View {
            if let barFontSize {
                content.menuStyle(.button).buttonStyle(BarTextButtonStyle(fontSize: barFontSize)).menuIndicator(.hidden).fixedSize()
            } else {
                content.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
    }

    private func sortChoice(_ name: String, current: NoteQuery.Sort) -> some View {
        Button {
            let key: NoteQuery.Sort.Key = ListDefinition.field(named: name).map { .field($0) } ?? .property(name)
            // Dates newest first, at first; words from A.
            let descending = key == .field(.modified) || key == .field(.created)
            var changed = list; changed.sort = [NoteQuery.Sort(key, descending: descending)]; write(changed)
        } label: {
            let shown = ListTable.heading(name)
            if Self.name(of: current.key).lowercased() == name.lowercased() { Label(shown, systemImage: "checkmark") } else { Text(shown) }
        }
    }

    static func name(of key: NoteQuery.Sort.Key) -> String {
        switch key {
        case .field(let field): ListDefinition.name(of: field)
        case .property(let name): name
        }
    }

    /// How many properties show in a menu before More properties.
    private static let shortList = 10

    /// The properties to offer in the sort and columns menus, in two parts. Straight in the
    /// menu: the list's columns and `extra`, then the properties its notes use most, up to
    /// `shortList`. Under More properties, A to Z: the rest its notes use, or, with
    /// `restFromVault`, the rest the vault uses (a column can be added before any of the
    /// notes has a value for it). Until the notes' properties are known, and for a list that
    /// finds none, the vault's stand in. Never the list's own properties, nor any named like a
    /// note fact.
    private func propertyChoices(including extra: [String], restFromVault: Bool) -> (top: [String], rest: [String]) {
        let facts = Set(["title", "folder", "date edited", "date created"] + (page?.ownColumns ?? []).map { $0.lowercased() })
        let vault = store.propertySummaries.map(\.name)
        let used = usedProperties.flatMap { $0.isEmpty ? nil : $0 } ?? vault
        var seen = Set<String>()
        func add(_ name: String, to names: inout [String]) {
            let lowered = name.lowercased()
            guard !facts.contains(lowered), !ListDefinition.isListKey(name), seen.insert(lowered).inserted else { return }
            names.append(name)
        }
        var top: [String] = []
        for name in list.columns + extra { add(name, to: &top) }
        for name in used where top.count < Self.shortList { add(name, to: &top) }
        var rest: [String] = []
        for name in restFromVault ? used + vault : used { add(name, to: &rest) }
        rest.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        return (top, rest)
    }

    private func columnToggle(_ name: String) -> some View {
        Toggle(ListTable.heading(name), isOn: Binding(
            get: { list.columns.contains { $0.lowercased() == name.lowercased() } },
            set: { isOn in
                var changed = list
                changed.columns.removeAll { $0.lowercased() == name.lowercased() }
                if isOn { changed.columns.append(name) }
                write(changed)
            }))
    }

    /// Which columns show after the title: the note facts, then the properties worth showing
    /// (see `propertyChoices`), with every other property in the vault under More
    /// properties. A tick by each shown. One kind of item throughout, so each click reaches its
    /// own column.
    private var columnsMenu: some View {
        let choices = propertyChoices(including: [], restFromVault: true)
        return Menu {
            ForEach((page?.ownColumns ?? []) + ["folder", "date edited", "date created"], id: \.self) { name in columnToggle(name) }
            if !choices.top.isEmpty {
                Divider()
                ForEach(choices.top, id: \.self) { name in columnToggle(name) }
            }
            if !choices.rest.isEmpty {
                Menu("More properties") {
                    ForEach(choices.rest, id: \.self) { name in columnToggle(name) }
                }
            }
        } label: {
            if let page, page.part == .bar {
                Self.barLabel("Columns", systemImage: "tablecells", fontSize: page.fontSize)
            } else {
                Label("Columns", systemImage: "tablecells")
                    .foregroundStyle(.secondary)
            }
        }
        .help("Choose the columns")
        .modifier(MenuLook(barFontSize: page?.part == .bar ? page?.fontSize : nil))
    }
}

/// A button in a list note's bar (its order, its columns, New): its text with room each
/// side, on a rounded shade under the pointer, darker while pressed, as the top bar's icons are.
/// Its height and padding scale with the bar's text, as ⌘+ and ⌘− change it.
private struct BarTextButtonStyle: ButtonStyle {
    let fontSize: CGFloat
    /// Its text's colour: New's is the accent colour.
    var tint: Color = .primary
    /// How far its text is in from its shading's ends, and its corners.
    static let padding: CGFloat = 8
    static var cornerRadius: CGFloat { ListPanel.barShadeCorner }

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, height: ListPanel.barShadeHeight(fontSize: fontSize), tint: tint)
    }

    private struct Face: View {
        let configuration: Configuration
        let height: CGFloat
        let tint: Color
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(tint)
                .padding(.horizontal, BarTextButtonStyle.padding)
                .frame(height: height)
                .background {
                    RoundedRectangle(cornerRadius: BarTextButtonStyle.cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.07 : 0))
                }
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                // A pointing hand, as over the table's rows: in the note, the text's I-beam otherwise.
                .pointingHand()
                .animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

/// A filter, drawn as a token: shaped as the bar's buttons are (see `BarTextButtonStyle`),
/// its symbol and name the same gap apart, on a light shade that darkens under the pointer,
/// where a click opens it.
private struct ChipLabel: View {
    let text: String
    let systemImage: String
    /// What a click on it does (opens it, to change it), if anything.
    var open: (() -> Void)?
    /// With a button to take it away, if given.
    var remove: (() -> Void)?
    @State private var isHovered = false
    @State private var isOverRemove = false

    var body: some View {
        let fontSize = ListFilters.tokenFontSize
        HStack(spacing: (fontSize * 0.4).rounded()) {
            Image(systemName: systemImage)
                .font(.system(size: (fontSize * 0.9).rounded(), weight: .medium))
                .foregroundStyle(LightLook.now.isOneShape ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            Text(text)
                .lineLimit(1)
                .foregroundStyle(LightLook.now.isOneShape ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
            if let remove, LightLook.now.isOneShape {
                ChipRemove(help: "Remove", action: remove)
            } else if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: (fontSize * 0.7).rounded(), weight: .semibold))
                        .foregroundStyle(isOverRemove ? .primary : .secondary)
                        .frame(width: 16, height: 16)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.primary.opacity(isOverRemove ? 0.1 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isOverRemove = $0 }
                .help("Remove")
            }
        }
        .fixedSize()
        .padding(.leading, BarTextButtonStyle.padding)
        // The × has room of its own: a little less beyond it.
        .padding(.trailing, remove == nil ? BarTextButtonStyle.padding : LightLook.now.isOneShape ? 0 : 4)
        .frame(height: ListFilters.tokenLine)
        .background {
            // One of its filters: as one in use over a list is.
            let isPointedAt = isHovered && open != nil && !isOverRemove
            if LightLook.now.isOneShape {
                ChipFace(isLit: isHovered)
            } else {
                RoundedRectangle(cornerRadius: BarTextButtonStyle.cornerRadius, style: .continuous).fill(Color.primary.opacity(isPointedAt ? 0.12 : 0.07))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: BarTextButtonStyle.cornerRadius, style: .continuous))
        .onHover { isHovered = $0 }
        .onTapGesture { open?() }
        // A pointing hand, as over the table's rows: in the note, the text's I-beam otherwise.
        .pointingHand()
        .animation(.easeOut(duration: 0.1), value: isHovered)
        .animation(.easeOut(duration: 0.1), value: isOverRemove)
    }
}

/// Add filter (or Edit filters): an outline the shape of a token, with no fill, so it reads
/// as a way to add or change them rather than one of them. Outline and text darken under the
/// pointer.
private struct AddFilterButton: View {
    var title = "Add filter"
    var systemImage = "plus"
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: chipCorner(BarTextButtonStyle.cornerRadius), style: .continuous)
        Button(action: action) {
            ListFilters.barLabel(title, systemImage: systemImage, fontSize: ListFilters.tokenFontSize)
                .foregroundStyle(isHovered ? .primary : .secondary)
                .padding(.horizontal, BarTextButtonStyle.padding)
                .frame(height: ListFilters.tokenLine)
                .overlay(shape.strokeBorder(Color.primary.opacity(isHovered ? 0.4 : 0.18), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .pointingHand()
        .animation(.easeOut(duration: 0.1), value: isHovered)
    }
}

// MARK: Embedded in a note

/// A list embedded in another note (`![[Books to read]]` alone on a line): the first notes it
/// finds, drawn above the embed, with a way to open the list for the rest.
struct ListEmbed: View {
    let listID: Note.ID
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let paneID: VaultModel.NotePane.ID
    static let rows = 10

    var body: some View {
        if let list = store.listDefinition(of: listID), let ids = store.noteIDs(matching: list.query) {
            ListResults(list: list, listID: listID, ids: ids, limit: Self.rows, moreLabel: "Show all \(ids.count)",
                        more: { model.open(listID, inPane: paneID, as: .here) },
                        model: model, store: store, paneID: paneID, write: nil)
                .font(.callout)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// How tall it is for a list finding `count` notes.
    static func height(count: Int, hasColumns: Bool) -> CGFloat {
        ListResults.height(showing: rowsShown(of: count, limit: rows), of: count) + 4
    }
}

/// A list written in a note, as a `list` block, drawn in place of its lines: its filters, as
/// in a list note, then its first 10 notes, then Show all, which unfolds it in place (50 rows
/// at a time, for a long list), and Show fewer, which folds it again. How far it's unfolded,
/// and how tall its filters are, is kept by the note's session, while the note is open. Its
/// changes are written into the block's lines.
struct ListBlockEmbed: View {
    let list: ListDefinition
    /// Which `list` block of the note it is, from 0.
    let index: Int
    @ObservedObject var session: EditorSession
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let paneID: VaultModel.NotePane.ID
    static let folded = 10, step = 50
    /// What it found before its list changed, shown until what the changed one finds is known.
    @State private var lastIDs: [Note.ID]?

    var body: some View {
        let id = Self.listID(note: session.note.id, index: index)
        let found = store.noteIDs(matching: list.query)
        VStack(alignment: .leading, spacing: Self.filtersGap) {
            ListFilters(list: list, listID: id, model: model, store: store, write: write,
                        convertToTable: { Task { await Self.convertToTable(list, at: index, ids: found ?? lastIDs, session: session, store: store) } })
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: FiltersHeight.self, value: geometry.size.height)
                })
            if let ids = found ?? lastIDs {
                let rows = session.rows(ofListBlock: index)
                ListResults(list: list, listID: id, ids: ids, limit: rows,
                            moreLabel: rows == Self.folded ? "Show all \(ids.count)" : "Show more",
                            more: { session.showRows(rows == Self.folded ? Self.step : rows + Self.step, ofListBlock: index) },
                            model: model, store: store, paneID: paneID, write: write,
                            less: Self.canFold(count: ids.count, rows: rows) ? ("Show fewer", { session.showRows(Self.folded, ofListBlock: index) }) : nil,
                            wrapsRows: false)
            }
        }
        .font(.callout)
        // Set apart from the note's text, in an outline.
        .padding(.horizontal, Self.inset)
        .padding(.vertical, Self.insetY)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        .onChange(of: found) { _, found in
            if let found { lastIDs = found }
        }
        // Its room is made for a line of filters at first; more lines, and the room grows.
        .onPreferenceChange(FiltersHeight.self) { height in
            session.setFiltersHeight(height, ofListBlock: index)
        }
    }

    private func write(_ changed: ListDefinition) {
        session.writeListBlock(changed, at: index)
    }

    /// Writes all its notes, not only those shown, as a table in its place.
    static func convertToTable(_ list: ListDefinition, at index: Int, ids: [Note.ID]?, session: EditorSession, store: VaultStore) async {
        guard let ids else { return NSSound.beep() }
        let notes = ids.compactMap { store.notesByID[$0] }
        let properties = list.columns.filter { ListDefinition.field(named: $0) == nil }
        let values = await store.propertyValues(properties, of: notes.map(\.id))
        session.replaceListBlock(at: index, with: ListResults.markdownTable(list: list, notes: notes, values: values, store: store))
    }

    private struct FiltersHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    /// What it's known by, on this Mac (its columns' widths, say), and as a list just made:
    /// the note, and which block.
    static func listID(note: Note.ID, index: Int) -> String { "\(note)#list-\(index)" }

    /// The height of the filters before they're drawn (a line of them, and the menus under
    /// them), and the room under them.
    static let filtersLine: CGFloat = 24 + ListFilters.lineGap + ListFilters.menusHeight, filtersGap: CGFloat = 8
    /// How far in from its outline it's drawn, at the sides, and at the top and bottom.
    static let inset: CGFloat = 12, insetY: CGFloat = 10

    private static func canFold(count: Int, rows: Int) -> Bool { rows > folded && count > folded }

    /// How tall it is for a list finding `count` notes, showing up to `rows` of them, under
    /// filters `filters` tall.
    static func height(count: Int, rows: Int, filters: CGFloat) -> CGFloat {
        let shown = rowsShown(of: count, limit: rows)
        let buttons = count > shown || canFold(count: count, rows: rows)
        return filters + filtersGap + ListResults.countHeight + (shown > 0 ? ListResults.tableHeight(rows: shown) : 0)
            + (buttons ? ListResults.moreHeight : 0) + 4 + insetY * 2
    }
}

// MARK: What it finds

/// The notes a list finds, as a table: the title, then a column for each property it shows.
/// A row opens its note (⌘-click in a new tab, ⌥-click on the other side).
struct ListResults: View {
    let list: ListDefinition
    /// The list's note, by which its columns' widths are remembered.
    let listID: Note.ID
    let ids: [Note.ID]
    /// How many rows show, and what shows the rest.
    let limit: Int
    let moreLabel: String
    let more: () -> Void
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let paneID: VaultModel.NotePane.ID
    /// Changes the list (sorting by a column, moving one); nil where it's shown in another
    /// note, which shows it as it is, its rows one line each.
    let write: ((ListDefinition) -> Void)?
    /// A second button beside `more`, to show fewer: a list written in a note, unfolded.
    var less: (label: String, action: () -> Void)? = nil
    /// Whether rows wrap to show all of a long value; by default, where it can be changed. A
    /// list written in a note can be changed, but its rows are a line each, as its room is
    /// made before it's drawn.
    var wrapsRows: Bool? = nil
    /// Whether the count of notes shows above the table; a list note shows it with its filters.
    var showsCount = true
    /// The note's text size, for a list note's own table (see `ListTable`).
    var pageFontSize: CGFloat? = nil
    /// Its headings' size, for a list note's own table.
    var pageHeadingSize: CGFloat? = nil
    /// A list note's: how far its heading row is held down as the note scrolls.
    var stick: ListStick? = nil
    /// Its columns' first widths, where they're not the usual ones.
    var firstWidths: [String: CGFloat] = [:]
    /// The shown rows' property values, from the index, as of these rows and columns.
    @State private var values: [Note.ID: [String: [String]]] = [:]
    @State private var tableHeight: CGFloat = ListTable.headerHeight

    var body: some View {
        let limit = rowsShown(of: ids.count, limit: limit)
        let shown = Array(ids.prefix(limit)).compactMap { store.notesByID[$0] }
        VStack(alignment: .leading, spacing: 0) {
            if showsCount { Self.countLine(ids.count) }
            if !shown.isEmpty {
                ListTable(columns: list.columns,
                          rows: shown.map { note in ListTable.Row(id: note.id, title: note.title, cells: list.columns.map { value(of: $0, for: note) }) },
                          sort: list.sort.first ?? NoteQuery.Sort(.modified, descending: true),
                          wraps: wrapsRows ?? (write != nil), listID: listID, height: $tableHeight,
                          open: { id, destination in model.open(id, inPane: paneID, as: destination) },
                          sortBy: write.map { write in { column, descending in
                              var changed = list
                              let key: NoteQuery.Sort.Key = column == ListTable.titleID ? .field(.title)
                                  : ListDefinition.field(named: column).map { .field($0) } ?? .property(column)
                              changed.sort = [NoteQuery.Sort(key, descending: descending)]
                              write(changed)
                          } },
                          reorder: write.map { write in { columns in
                              var changed = list
                              changed.columns = columns
                              write(changed)
                          } },
                          pageFontSize: pageFontSize, pageHeadingSize: pageHeadingSize, stick: stick, firstWidths: firstWidths)
                    // Set by what it finds; one line a row where it's embedded, whose room is
                    // made before it's laid out.
                    .frame(height: wrapsRows ?? (write != nil) ? tableHeight : Self.tableHeight(rows: shown.count))
            }
            if ids.count > shown.count || less != nil {
                HStack(spacing: 16) {
                    if ids.count > shown.count { Button(moreLabel, action: more) }
                    if let less { Button(less.label, action: less.action) }
                }
                .buttonStyle(.link)
                .frame(height: Self.moreHeight)
                .padding(.leading, pageFontSize == nil ? 0 : ListTable.edgeInset)
            }
        }
        .task(id: ValuesKey(columns: list.columns, ids: Array(ids.prefix(limit)), generation: store.indexGeneration)) {
            let properties = list.columns.filter { ListDefinition.field(named: $0) == nil }
            values = await store.propertyValues(properties, of: Array(ids.prefix(limit)))
        }
    }

    static let countHeight: CGFloat = 22, moreHeight: CGFloat = 26

    /// "14 notes", above the table.
    static func countLine(_ count: Int) -> some View {
        Text(count == 1 ? "1 note" : "\(count) notes")
            .foregroundStyle(.secondary)
            .frame(height: countHeight, alignment: .topLeading)
    }

    static func tableHeight(rows: Int) -> CGFloat {
        ListTable.headerHeight + CGFloat(rows) * (ListTable.rowHeight + ListTable.rowGap)
    }

    /// How tall it is embedded, showing `count` notes of `total`, a line each.
    static func height(showing count: Int, of total: Int) -> CGFloat {
        countHeight + (count > 0 ? tableHeight(rows: count) : 0) + (total > count ? moreHeight : 0)
    }

    private struct ValuesKey: Equatable {
        let columns: [String]
        let ids: [Note.ID]
        let generation: Int
    }

    private func value(of column: String, for note: Note) -> String {
        Self.value(of: column, for: note, values: values, store: store, keepsLinks: false)
    }

    /// What a cell shows: a note fact, or the property's values as written, a date as the Mac
    /// writes it (6 Nov 2026) and, unless `keepsLinks`, a link as its name.
    static func value(of column: String, for note: Note, values: [Note.ID: [String: [String]]],
                      store: VaultStore, keepsLinks: Bool) -> String {
        switch ListDefinition.field(named: column) {
        case .title: return note.title
        case .folder: return FolderTree.folder(of: note.id)
        case .created: return note.created.formatted(date: .abbreviated, time: .omitted)
        case .modified: return note.modified.formatted(date: .abbreviated, time: .omitted)
        case nil:
            let written = values[note.id]?[column.lowercased()] ?? []
            if store.listValueKind(ofProperty: column) == .date {
                return written.map(ListVocabulary.shownDate).joined(separator: ", ")
            }
            return written.map { value in
                guard !keepsLinks, value.hasPrefix("[["), value.hasSuffix("]]") else { return value }
                return String(value.dropFirst(2).dropLast(2).split(separator: "|").last ?? "")
            }.joined(separator: ", ")
        }
    }

    /// A list's notes as a Markdown table, as they are now: a link to each note, then a
    /// column for each property it shows, headed as its table is. Links in its values stay
    /// links; pipes are escaped, so nothing splits a cell.
    static func markdownTable(list: ListDefinition, notes: [Note], values: [Note.ID: [String: [String]]], store: VaultStore) -> String {
        let header = ["Title"] + list.columns.map(ListTable.heading)
        let rows = notes.map { note in
            ["[[\(LinkResolver.linkText(for: note))]]"]
                + list.columns.map { value(of: $0, for: note, values: values, store: store, keepsLinks: true) }
        }
        return MarkdownTable(alignments: Array(repeating: .none, count: header.count),
                             rows: ([header] + rows).map { $0.map(MarkdownTable.cellText) }).markdown()
    }
}

/// Lays its views out in rows, wrapping as they fill the width.
private struct ListFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing = FilterChip.lineSpacing

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews.map { $0.sizeThatFits(.unspecified) }, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in arrange(sizes, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - sizes[index].height) / 2), proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ sizes: [CGSize], width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, size) in sizes.enumerated() {
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width { rows.append(Row()) }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
