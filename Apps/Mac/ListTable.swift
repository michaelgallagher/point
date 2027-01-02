import AppKit
import EditorKit
import IndexKit
import SwiftUI
import VaultKit

/// The notes a list finds, in a Mac table: a heading for each column (the title first),
/// clicked to sort and clicked again to reverse, dragged to reorder (the title stays first),
/// and its edge dragged to resize; titles that turn link blue under the pointer, a click
/// opening the note. Text too long for its column runs onto more lines, or, where the table
/// must be a set height (a list embedded in a note), is cut short.
///
/// Two forms: a list block's, small and fitted to the width it's given; and a list note's
/// (`pageFontSize`), at the note's text size, its columns as wide as they're made, scrolling
/// sideways when they're wider than the room, its text in line with the note's.
struct ListTable: NSViewRepresentable {
    struct Row: Equatable {
        let id: Note.ID
        let title: String
        /// Each column's text, in the columns' order.
        let cells: [String]
    }

    /// The columns after the title, as the list names them.
    let columns: [String]
    let rows: [Row]
    /// The list's order, shown by the heading's arrow.
    let sort: NoteQuery.Sort
    /// Whether long text runs onto more lines.
    let wraps: Bool
    /// The list's note, by which column widths are remembered.
    let listID: Note.ID
    /// How tall the table is, laid out at its width.
    @Binding var height: CGFloat
    let open: (Note.ID, VaultModel.LinkDestination) -> Void
    /// Sorting by a column (its name, or "title"), descending or not; nil if it can't be.
    let sortBy: ((String, Bool) -> Void)?
    /// The columns after the title, in a new order; nil if they can't be moved.
    let reorder: (([String]) -> Void)?
    /// The note's text size, for a list note's own table; nil for a list block's.
    var pageFontSize: CGFloat? = nil
    /// Its headings' size: the bar's text's, scaled as the note's text is.
    var pageHeadingSize: CGFloat? = nil
    /// The column that takes up the slack, wider or narrower with the table, until any width is
    /// dragged; nil for the last, which only widens.
    var flexible: String? = nil
    /// What's darker where a cell says it: the tag, in what a note says of it.
    var emphasis: String? = nil
    /// A list note's: how far its heading row is held down, kept in sight as the note scrolls.
    var stick: ListStick? = nil
    /// Columns' widths until they're changed by hand, for those that shouldn't have the usual ones.
    var firstWidths: [String: CGFloat] = [:]

    /// Its text, and the heights of its heading row and its rows.
    struct Metrics: Equatable {
        let font: NSFont
        /// The headings': a list note's are the size of the bar's text above them, and the weight of its count.
        var headingFont: NSFont = .systemFont(ofSize: NSFont.systemFontSize)
        let headerHeight: CGFloat
        /// A row's height when it's one line, and the space between rows.
        let rowHeight: CGFloat
        let rowGap: CGFloat
        /// The room above and below a row's text.
        let rowPad: CGFloat
        /// How far a row's text is raised from the middle: a line's room for descenders, below
        /// its baseline, made it look low.
        var textLift: CGFloat = 0
        /// How much wider a list note's columns are than at 15pt text, so they keep their
        /// words a line as ⌘+ and ⌘− scale the text; widths are saved at 15pt.
        var widthScale: CGFloat { isPage && !isInNote ? font.pointSize / 15 : 1 }
        /// Drawn as a list note's own table is: its headings, lines and room at the rows' ends.
        let isPage: Bool
        /// In a note's text, in an outline: drawn as a list note's, but its columns share its
        /// width, it never scrolls sideways, and the outline is its foot.
        var isInNote = false
        /// How far its text is in from the ends of its rows.
        var edge: CGFloat { isInNote ? ListTable.inNoteEdgeInset : ListTable.edgeInset }

        static var fitted: Metrics { Metrics(font: .systemFont(ofSize: NSFont.systemFontSize), headerHeight: ListTable.headerHeight,
                                    rowHeight: ListTable.rowHeight, rowGap: ListTable.rowGap, rowPad: 1, isPage: false) }

        /// A list note's: the note's text size, with room above and below each row's text,
        /// and the heading row as tall as a row (as the bar above it is), line to line.
        /// Everything comes from the text size, so the rows grow and shrink with ⌘+ and ⌘−.
        /// At the usual size (14) that's 32 points, as a month held at the top of the notes
        /// list is, so the lines under them meet across the panes.
        static func page(fontSize: CGFloat, headingSize: CGFloat) -> Metrics {
            let font = NSFont.systemFont(ofSize: fontSize)
            let line = ceil(font.ascender - font.descender + font.leading)
            let pad = (fontSize * 0.5).rounded() + 0.5
            return Metrics(font: font, headingFont: .systemFont(ofSize: headingSize, weight: .semibold),
                           headerHeight: line + pad * 2, rowHeight: line + pad * 2, rowGap: 0, rowPad: pad, textLift: 1.5, isPage: true)
        }

        /// A list's in a note's text: a list note's sizes, in an outline.
        static func inNote(fontSize: CGFloat, headingSize: CGFloat) -> Metrics {
            var metrics = page(fontSize: fontSize, headingSize: headingSize)
            metrics.isInNote = true
            return metrics
        }

        /// How tall the headings and `rows` rows are, a line each.
        func height(rows: Int) -> CGFloat { headerHeight + CGFloat(rows) * (rowHeight + rowGap) }
    }

    /// In a note's text: its text and heights, in place of those the sizes above give.
    var inNote: Metrics? = nil
    /// Told how much taller its rows are than a line each, as their text wraps, and its width:
    /// a list in a note, whose room in the text is made to fit.
    var onWrap: ((_ extra: CGFloat, _ width: CGFloat) -> Void)? = nil

    var metrics: Metrics {
        inNote ?? pageFontSize.map { Metrics.page(fontSize: $0, headingSize: pageHeadingSize ?? ListPanel.barFontSize(scale: 1)) } ?? .fitted
    }

    /// The room between columns, and how far a column's text is in from its edge: where a list
    /// note's table starts, to the left of the note's text, so its text lines up with it.
    static let columnGap: CGFloat = 12
    static var textInset: CGFloat { columnGap / 2 + ListCellView.inset }
    /// How far in a list note's table's text is from the ends of its rows (and its bar's from
    /// its ends): its first column's from the left, its last's from the right.
    static let edgeInset: CGFloat = 24
    /// The same, for a list in a note's text, in its outline.
    static let inNoteEdgeInset: CGFloat = 14

    /// The lines that bound a list note's list and its parts (below its bar, under
    /// its headings and its last row): a touch darker than the lines between rows.
    static var boundLineColor: NSColor {
        // (As the top bar's own line, where they match it.)
        if LightLook.now.listBarsLikeTop { return .separatorColor }
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.2) : NSColor(white: 0, alpha: 0.17)
        }
    }

    static let titleID = "title"
    nonisolated static let headerHeight: CGFloat = 28
    /// A row's height when it's one line, with the space between rows.
    nonisolated static let rowHeight: CGFloat = 20
    nonisolated static let rowGap: CGFloat = 4
    static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    func makeNSView(context: Context) -> NSScrollView {
        let table = ListNSTableView()
        table.style = .plain
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.selectionHighlightStyle = .none
        table.gridStyleMask = []
        let metrics = metrics
        table.intercellSpacing = NSSize(width: Self.columnGap, height: metrics.rowGap)
        table.rowHeight = metrics.rowHeight
        // A list note's columns keep the widths they're made; a list block's share its width.
        table.columnAutoresizingStyle = metrics.isPage && !metrics.isInNote ? .noColumnAutoresizing : .uniformColumnAutoresizingStyle
        table.allowsColumnReordering = reorder != nil
        table.allowsColumnResizing = true
        table.allowsColumnSelection = false
        table.focusRingType = .none
        let header = metrics.isPage ? ListHeaderView(frame: NSRect(x: 0, y: 0, width: 100, height: metrics.headerHeight))
            : NSTableHeaderView(frame: NSRect(x: 0, y: 0, width: 100, height: metrics.headerHeight))
        (header as? ListHeaderView)?.fillsWidth = metrics.isInNote
        table.headerView = header
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.action = #selector(Coordinator.clicked(_:))

        let scroll = PassThroughScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = metrics.isPage && !metrics.isInNote
        scroll.autohidesScrollers = true
        scroll.scrollsSideways = metrics.isPage && !metrics.isInNote
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.onLayout = { [weak coordinator = context.coordinator] in coordinator?.widthChanged() }
        stick?.tableScroll = scroll
        scroll.stuckBarHeight = metrics.isPage && !metrics.isInNote ? metrics.headerHeight + 1 : 0
        context.coordinator.table = table
        context.coordinator.parent = self
        context.coordinator.sync()
        return scroll
    }

    /// The room it's given: its height is set from outside (see `ListPanel`), and its width is
    /// the list's. Asked as the note scrolls (SwiftUI lays a list in a note out again as it
    /// moves), AppKit's own answer, the scroll view's fitting size, cost a pass of Auto Layout
    /// each time.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.frame.width, height: proposal.height ?? nsView.frame.height)
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let scroll = scroll as? PassThroughScrollView {
            if let stick, stick.tableScroll !== scroll { stick.tableScroll = scroll }
            // The bar's height follows the text size (⌘+ and ⌘−).
            scroll.stuckBarHeight = metrics.isPage && !metrics.isInNote ? metrics.headerHeight + 1 : 0
        }
        context.coordinator.table?.allowsColumnReordering = reorder != nil
        context.coordinator.sync()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    // MARK: Widths, remembered for each list

    private static let widthsKey = "listColumnWidths"

    static func savedWidths(for listID: Note.ID) -> [String: CGFloat] {
        let all = UserDefaults.standard.dictionary(forKey: widthsKey) as? [String: [String: Double]] ?? [:]
        return (all[listID] ?? [:]).mapValues { CGFloat($0) }
    }

    static func saveWidths(_ widths: [String: CGFloat], for listID: Note.ID) {
        var all = UserDefaults.standard.dictionary(forKey: widthsKey) as? [String: [String: Double]] ?? [:]
        all[listID] = widths.mapValues { Double($0) }
        UserDefaults.standard.set(all, forKey: widthsKey)
    }

    /// A column's heading: its name in sentence case.
    static func heading(_ name: String) -> String {
        name.prefix(1).uppercased() + name.dropFirst()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: ListTable
        weak var table: ListNSTableView?
        private var shownRows: [Row] = []
        private var shownColumns: [String] = []
        private var shownWraps = false
        private var shownMetrics: Metrics?
        /// Its text and heights, as last shown (asked for every row).
        private var metrics: Metrics { shownMetrics ?? parent.metrics }
        /// Set while the table is changed to match the list, so its changes aren't taken
        /// as the person's.
        private var isSyncing = false
        private var lastWidth: CGFloat = 0
        /// A list note's columns' widths as made (saved, or the first ones): its last is
        /// widened past its own to fill the table, when they don't.
        private var naturalWidths: [String: CGFloat] = [:]

        init(parent: ListTable) {
            self.parent = parent
        }

        /// Makes the table show the list as it is now.
        func sync() {
            guard let table else { return }
            isSyncing = true
            defer { isSyncing = false }
            let wanted = [ListTable.titleID] + parent.columns
            let metrics = parent.metrics
            // A new text size remakes the columns too.
            let columnsChanged = table.tableColumns.map(\.identifier.rawValue) != wanted || metrics != shownMetrics
            if columnsChanged {
                shownMetrics = metrics
                table.rowHeight = metrics.rowHeight
                if let header = table.headerView, header.frame.height != metrics.headerHeight {
                    header.setFrameSize(NSSize(width: header.frame.width, height: metrics.headerHeight))
                    table.enclosingScrollView?.tile()
                }
                let widths = ListTable.savedWidths(for: parent.listID)
                for column in table.tableColumns { table.removeTableColumn(column) }
                for name in wanted {
                    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
                    column.title = name == ListTable.titleID ? "Title" : ListTable.heading(name)
                    column.headerToolTip = column.title
                    column.minWidth = name == ListTable.titleID ? 120 : 50
                    if metrics.isPage { column.headerCell = ListHeaderCell(textCell: column.title, font: metrics.headingFont) }
                    column.width = ((widths[name] ?? parent.firstWidths[name] ?? (name == ListTable.titleID ? (metrics.isPage ? 300 : 240) : (metrics.isPage ? 160 : 120)))
                                    * metrics.widthScale).rounded()
                    naturalWidths[name] = column.width
                    column.resizingMask = [.autoresizingMask, .userResizingMask]
                    column.sortDescriptorPrototype = parent.sortBy == nil ? nil : NSSortDescriptor(key: name, ascending: true)
                    table.addTableColumn(column)
                }
                if metrics.isPage, !metrics.isInNote { fitColumns() } else { shareWidth() }
                table.headerView?.needsDisplay = true
                shownColumns = parent.columns
            }
            // The heading's arrow: the list's order.
            let key = sortKey(parent.sort)
            let descriptors = parent.sortBy == nil ? [] : [NSSortDescriptor(key: key, ascending: !parent.sort.descending)]
            if table.sortDescriptors != descriptors { table.sortDescriptors = descriptors }
            for column in table.tableColumns {
                // (A list embedded from its own note shows its order, though it isn't changed here.)
                let isSorted = column.identifier.rawValue.lowercased() == key.lowercased() && (parent.sortBy != nil || metrics.isInNote)
                if let cell = column.headerCell as? ListHeaderCell {
                    let descending = isSorted ? parent.sort.descending : nil
                    if cell.sortedDescending != descending { cell.sortedDescending = descending; table.headerView?.needsDisplay = true }
                } else {
                    table.setIndicatorImage(isSorted ? NSImage(named: parent.sort.descending ? "NSDescendingSortIndicator" : "NSAscendingSortIndicator") : nil,
                                            in: column)
                }
            }
            if parent.rows != shownRows || parent.wraps != shownWraps {
                let before = shownRows
                shownRows = parent.rows
                table.hoveredRow = -1
                if columnsChanged || parent.wraps != shownWraps || before.isEmpty {
                    shownWraps = parent.wraps
                    table.reloadData()
                } else {
                    changeRows(from: before, to: parent.rows, in: table)
                }
            }
            measure()
        }

        /// Changes the table from one set of rows to another, as its filters or order change:
        /// rows that go fade out, rows that come fade in, and rows that stay are kept, redrawn
        /// only if what they show has changed, so the change reads as a change, not a reload.
        private func changeRows(from before: [ListTable.Row], to after: [ListTable.Row], in table: NSTableView) {
            let difference = after.map(\.id).difference(from: before.map(\.id))
            if !difference.isEmpty {
                table.beginUpdates()
                for case .remove(let offset, _, _) in difference.removals.reversed() {
                    table.removeRows(at: IndexSet(integer: offset), withAnimation: .effectFade)
                }
                for case .insert(let offset, _, _) in difference.insertions {
                    table.insertRows(at: IndexSet(integer: offset), withAnimation: .effectFade)
                }
                table.endUpdates()
            }
            let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let changed = IndexSet(after.indices.filter { index in old[after[index].id].map { $0 != after[index] } ?? false })
            if !changed.isEmpty {
                table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
                // Reloading a row keeps its height: new text may need more lines, or fewer.
                if shownWraps { takeNewHeights(changed, in: table) }
            }
        }

        /// The sort's column: "title", a note fact's name, or the property's.
        private func sortKey(_ sort: NoteQuery.Sort) -> String {
            switch sort.key {
            case .field(.title): ListTable.titleID
            case .field(let field): parent.columns.first { ListDefinition.field(named: $0) == field } ?? ListDefinition.name(of: field)
            case .property(let name): parent.columns.first { $0.lowercased() == name.lowercased() } ?? name
            }
        }

        /// A list note's table: each column at its width as made, its last widened to fill the
        /// table if they don't; the first and last with room at the row's ends.
        private func fitColumns() {
            guard metrics.isPage, !metrics.isInNote, let table, let scroll = table.enclosingScrollView else { return }
            let wasSyncing = isSyncing
            isSyncing = true
            defer { isSyncing = wasSyncing }
            let columns = table.tableColumns
            for column in columns {
                let name = column.identifier.rawValue
                let natural = naturalWidths[name] ?? column.width
                if column.width != natural { column.width = natural }
            }
            insetHeadings()
            if let flexible = flexibleColumn(in: table) {
                flexible.width = max(flexible.width + scroll.roomForColumns - table.columnsWidth, Self.narrowestFlexible * metrics.widthScale).rounded(.down)
            }
            if let last = columns.last {
                let room = scroll.roomForColumns - table.columnsWidth
                if room > 0.5 { last.width += room }
            }
            table.headerView?.needsDisplay = true
            // The widths may have changed (the last column widened, or narrowed with the
            // pane): wrapped rows take new heights, or they keep heights measured at the old.
            remeasureRows()
        }

        /// The headings' room each side: more at the row's ends, as the cells under them have.
        private func insetHeadings() {
            guard let columns = table?.tableColumns else { return }
            for (index, column) in columns.enumerated() {
                guard let cell = column.headerCell as? ListHeaderCell else { continue }
                cell.leadingInset = index == 0 ? metrics.edge : ListTable.textInset
                cell.trailingInset = index == columns.count - 1 ? metrics.edge : ListTable.textInset
            }
        }

        private static let narrowestFlexible: CGFloat = 160

        /// The column that takes up the slack, while its widths are Point's own.
        private func flexibleColumn(in table: NSTableView) -> NSTableColumn? {
            guard let name = parent.flexible, ListTable.savedWidths(for: parent.listID)[name] == nil else { return nil }
            return table.tableColumns.first { $0.identifier.rawValue == name }
        }

        /// Has the table ask every row's height again, when its text wraps.
        private func remeasureRows() {
            guard shownWraps, let table, table.numberOfRows > 0 else { return }
            takeNewHeights(IndexSet(integersIn: 0..<table.numberOfRows), in: table)
        }

        /// Rows take their new heights: at once in a note's text, whose room for them changes at
        /// once too, or they'd be cut off until they'd slid to it.
        private func takeNewHeights(_ rows: IndexSet, in table: NSTableView) {
            guard metrics.isInNote else { return table.noteHeightOfRows(withIndexesChanged: rows) }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                table.noteHeightOfRows(withIndexesChanged: rows)
            }
        }

        /// Works out the table's height, laid out at its width, and passes it on.
        func measure() {
            guard let table else { return }
            let rowsHeight = shownRows.isEmpty ? 0 : table.rect(ofRow: shownRows.count - 1).maxY
            var height = metrics.headerHeight + rowsHeight
            // Room for a scroll bar that takes room (a mouse's, not a trackpad's), when it's
            // wider than the room it has.
            if let scroll = table.enclosingScrollView, scroll.hasHorizontalScroller, scroll.scrollerStyle == .legacy,
               table.columnsWidth > scroll.roomForColumns + 0.5 {
                height += NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            }
            if abs(height - parent.height) > 0.5 {
                DispatchQueue.main.async { [weak self] in self?.parent.height = height }
            }
            table.window?.invalidateCursorRects(for: table)
            // Not before it's been laid out: text wraps at a width.
            if let onWrap = parent.onWrap, !shownRows.isEmpty, let width = table.enclosingScrollView?.contentSize.width, width > 0 {
                let extra = max(height - metrics.height(rows: shownRows.count), 0)
                // After this layout pass, not during it: the note makes its room again.
                DispatchQueue.main.async { onWrap(extra, width) }
            }
        }

        /// The table was laid out at a new width: wrapped rows take new heights.
        func widthChanged() {
            guard let table, let width = table.enclosingScrollView?.contentSize.width, abs(width - lastWidth) > 0.5 else { return }
            lastWidth = width
            guard !metrics.isPage || metrics.isInNote else {
                fitColumns()
                return measure()
            }
            // The columns share the width, keeping their proportions.
            isSyncing = true
            shareWidth()
            isSyncing = false
            remeasureRows()
            measure()
        }

        /// Fits the columns to the table's width: as the table does, each by as much; or, with
        /// first widths of their own, in those proportions.
        private func shareWidth() {
            guard let table else { return }
            insetHeadings()
            let room = (table.enclosingScrollView?.contentSize.width ?? 0) - CGFloat(table.numberOfColumns) * table.intercellSpacing.width
            let total = table.tableColumns.reduce(0) { $0 + (naturalWidths[$1.identifier.rawValue] ?? $1.width) }
            guard metrics.isInNote || !parent.firstWidths.isEmpty, room > 0, total > 0 else { return table.sizeToFit() }
            for column in table.tableColumns { column.width = ((naturalWidths[column.identifier.rawValue] ?? column.width) * room / total).rounded(.down) }
        }

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int { shownRows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, shownRows.indices.contains(row) else { return nil }
            let id = NSUserInterfaceItemIdentifier("cell")
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? ListCellView ?? ListCellView(identifier: id)
            let isTitle = tableColumn.identifier.rawValue == ListTable.titleID
            let (leading, trailing) = cellInsets(of: tableColumn, in: tableView)
            cell.show(text(at: row, in: tableColumn), isTitle: isTitle, isHovered: isTitle && (tableView as? ListNSTableView)?.hoveredRow == row,
                      wraps: shownWraps, metrics: metrics, leading: leading, trailing: trailing, emphasis: isTitle ? nil : parent.emphasis)
            return cell
        }

        /// The room each side of a cell's text: more at the row's ends, in a list note's table.
        private func cellInsets(of column: NSTableColumn, in tableView: NSTableView) -> (CGFloat, CGFloat) {
            guard metrics.isPage else { return (ListCellView.inset, ListCellView.inset) }
            let extra = metrics.edge - ListTable.textInset
            return (ListCellView.inset + (column === tableView.tableColumns.first ? extra : 0),
                    ListCellView.inset + (column === tableView.tableColumns.last ? extra : 0))
        }

        private func text(at row: Int, in column: NSTableColumn) -> String {
            let name = column.identifier.rawValue
            if name == ListTable.titleID { return shownRows[row].title }
            guard let index = shownColumns.firstIndex(of: name), shownRows[row].cells.indices.contains(index) else { return "" }
            return shownRows[row].cells[index]
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            let metrics = metrics
            guard shownWraps, shownRows.indices.contains(row) else { return metrics.rowHeight }
            // As tall as its longest text, wrapped in its column: a line's height, and the
            // height of each line more. Measured as its label lays it out, at the label's
            // width (the column's, less the room between columns and its insets), so the
            // label's own padding is counted: text that just fits wrapped in the label
            // while the row was measured as a line.
            var extra: CGFloat = 0
            for (index, column) in tableView.tableColumns.enumerated() {
                let text = text(at: row, in: column)
                guard !text.isEmpty else { continue }
                let insets = cellInsets(of: column, in: tableView)
                let cellWidth = tableView.rect(ofColumn: index).width - tableView.intercellSpacing.width
                let width = max(cellWidth - insets.0 - insets.1, 20)
                extra = max(extra, ListCellView.textHeight(text, width: width, font: metrics.font) - ListCellView.lineHeight(metrics.font))
            }
            return metrics.rowHeight + max(extra, 0)
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = ListRowView()
            view.isHovered = (tableView as? ListNSTableView)?.hoveredRow == row
            view.isLast = row == shownRows.count - 1
            view.isPage = metrics.isPage
            view.isInNote = metrics.isInNote
            return view
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        @objc func clicked(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard shownRows.indices.contains(row) else { return }
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            parent.open(shownRows[row].id, flags.contains(.command) ? .newTab : flags.contains(.option) ? .otherSide : .here)
        }

        // MARK: Columns

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isSyncing, let descriptor = tableView.sortDescriptors.first, let key = descriptor.key else { return }
            // A new column sorts from A (or the lowest) first; the same one again reverses.
            let isSame = key.lowercased() == sortKey(parent.sort).lowercased()
            parent.sortBy?(key, isSame ? !parent.sort.descending : false)
        }

        func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool {
            // The title stays first.
            columnIndex != 0 && newColumnIndex != 0
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            guard !isSyncing, let table else { return }
            let order = table.tableColumns.map(\.identifier.rawValue).filter { $0 != ListTable.titleID }
            shownColumns = order
            // Another column may be last now: its room at the row's end, and the widening.
            if metrics.isPage {
                if metrics.isInNote { insetHeadings() } else { fitColumns() }
                table.reloadData()
            }
            if order != parent.columns { parent.reorder?(order) }
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard !isSyncing, let table else { return }
            // A list note's: the column dragged takes its new width as made, and the last
            // widens or narrows to fill.
            if metrics.isPage, !metrics.isInNote, let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
               (table.headerView?.resizedColumn ?? -1) >= 0 {
                // (From here the widths are the person's: the one that took the slack stays as it is.)
                if let flexible = flexibleColumn(in: table) { naturalWidths[flexible.identifier.rawValue] = flexible.width }
                naturalWidths[column.identifier.rawValue] = column.width
                ListTable.saveWidths(naturalWidths.mapValues { $0 / metrics.widthScale }, for: parent.listID)
                fitColumns()
            } else if !metrics.isPage || metrics.isInNote, (table.headerView?.resizedColumn ?? -1) >= 0 {
                // Remembered only when a column's edge is dragged, not as the table fits its width.
                var widths = ListTable.savedWidths(for: parent.listID)
                for column in table.tableColumns {
                    widths[column.identifier.rawValue] = column.width
                    naturalWidths[column.identifier.rawValue] = column.width
                }
                ListTable.saveWidths(widths, for: parent.listID)
            }
            remeasureRows()
            measure()
        }
    }
}

/// The table, with the row under the pointer known (its title turns link blue) and a
/// pointing hand over every row, since every row opens its note.
final class ListNSTableView: NSTableView {
    var hoveredRow = -1 {
        didSet {
            guard hoveredRow != oldValue else { return }
            for row in [oldValue, hoveredRow] where row >= 0 && row < numberOfRows {
                (view(atColumn: 0, row: row, makeIfNecessary: false) as? ListCellView)?.isHovered = row == hoveredRow
                (rowView(atRow: row, makeIfNecessary: false) as? ListRowView)?.isHovered = row == hoveredRow
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard !isUnderHeadings(event) else { hoveredRow = -1; return }
        hoveredRow = row(at: convert(event.locationInWindow, from: nil))
        NSCursor.pointingHand.set()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        hoveredRow = isUnderHeadings(event) ? -1 : row(at: convert(event.locationInWindow, from: nil))
    }

    /// Whether the pointer's over the heading row held down over the rows (a list note's, as
    /// it scrolls): the row under it isn't the one pointed at.
    private func isUnderHeadings(_ event: NSEvent) -> Bool {
        guard let header = headerView, header.window != nil else { return false }
        return header.visibleRect.contains(header.convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoveredRow = -1
        NSCursor.arrow.set()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard numberOfRows > 0 else { return }
        // Only where rows show: AppKit throws on a rect that's null (no rows in view).
        let rows = rect(ofRow: 0).union(rect(ofRow: numberOfRows - 1)).intersection(visibleRect)
        guard !rows.isNull, !rows.isEmpty, rows.origin.x.isFinite, rows.origin.y.isFinite else { return }
        addCursorRect(rows, cursor: .pointingHand)
    }
}

/// A row: a faint line between it and the next, and a faint fill under the pointer.
final class ListRowView: NSTableRowView {
    var isLast = false
    /// A list note's: lines and fill reach only as far as its columns, and the last row has a
    /// line under it too, a little darker, the list's foot.
    var isPage = false
    /// In a note's text: across the whole of its outline, which is its foot, so its last row has no line.
    var isInNote = false

    /// Where the columns end, in the row.
    private var columnsEnd: CGFloat {
        guard isPage, !isInNote else { return bounds.width }
        var view = superview
        while let current = view, !(current is NSTableView) { view = current.superview }
        return min((view as? NSTableView)?.columnsWidth ?? bounds.width, bounds.width)
    }
    var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        if isHovered {
            NSColor.labelColor.withAlphaComponent(0.03).setFill()
            // Up to the line at its foot (rows are drawn top down), and from the one above.
            let line = isPage ? 1 / (window?.backingScaleFactor ?? 2) : 1
            NSRect(x: 0, y: isFlipped ? bounds.minY : bounds.minY + line, width: columnsEnd, height: max(bounds.height - line, 0)).fill()
        }
    }

    override func drawSeparator(in dirtyRect: NSRect) {}

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !isLast || (isPage && !isInNote) else { return }
        // The line, at the row's foot (rows are drawn top down).
        // (The separator colour is mostly see-through already: its alpha is replaced, not scaled.)
        (isLast ? ListTable.boundLineColor : isPage ? NSColor.separatorColor : NSColor.separatorColor.withAlphaComponent(0.3)).setFill()
        let line = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: 0, y: isFlipped ? bounds.maxY - line : 0, width: columnsEnd, height: line).fill()
    }
}

/// A cell: its text, which wraps or is cut short; the title's in link blue under the pointer.
final class ListCellView: NSTableCellView {
    static let inset: CGFloat = 2
    private let label = NSTextField(wrappingLabelWithString: "")
    private var labelTop: NSLayoutConstraint?
    private var labelLeading: NSLayoutConstraint?
    private var labelTrailing: NSLayoutConstraint?
    private var isTitle = false
    var isHovered = false {
        didSet { if isTitle { label.textColor = isHovered ? .linkColor : .labelColor } }
    }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = ListTable.Metrics.fitted.font
        label.isSelectable = false
        label.drawsBackground = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        let top = label.topAnchor.constraint(equalTo: topAnchor, constant: 1)
        let leading = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset)
        let trailing = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset)
        (labelTop, labelLeading, labelTrailing) = (top, leading, trailing)
        NSLayoutConstraint.activate([leading, trailing, top])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ text: String, isTitle: Bool, isHovered: Bool, wraps: Bool, metrics: ListTable.Metrics,
              leading: CGFloat = inset, trailing: CGFloat = inset, emphasis: String? = nil) {
        self.isTitle = isTitle
        if labelLeading?.constant != leading { labelLeading?.constant = leading }
        if labelTrailing?.constant != -trailing { labelTrailing?.constant = -trailing }
        if label.font != metrics.font { label.font = metrics.font }
        let top = metrics.rowPad - metrics.textLift
        if labelTop?.constant != top { labelTop?.constant = top }
        label.stringValue = text
        label.maximumNumberOfLines = wraps ? 0 : 1
        label.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        label.textColor = isTitle ? (isHovered ? .linkColor : .labelColor) : .secondaryLabelColor
        if let emphasis, let range = Optional((text as NSString).range(of: emphasis, options: .caseInsensitive)), range.length > 0 {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = label.lineBreakMode
            let shown = NSMutableAttributedString(string: text, attributes: [.font: metrics.font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph])
            shown.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            label.attributedStringValue = shown
        }
        // The whole of it, over the cell, only when it's cut short.
        label.allowsExpansionToolTips = !wraps
        self.isHovered = isHovered
    }

    /// The label wraps at the width it's laid out at, so its height is the one the row was
    /// measured for; left to itself, it could wrap at a width from before.
    override func layout() {
        super.layout()
        // (Without the 2 points each side a label's frame has past where it's placed, which it
        // adds itself: with them, it could make itself a line too short, and cut its text.)
        let width = label.alignmentRect(forFrame: label.frame).width
        if width > 0, abs(label.preferredMaxLayoutWidth - width) > 0.5 {
            label.preferredMaxLayoutWidth = width
            super.layout()
        }
    }

    // Clicks go to the table, which opens the note.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A label like a cell's, to measure text as a cell's label lays it out.
    private static let measuringLabel: NSTextField = {
        let label = NSTextField(wrappingLabelWithString: "")
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        return label
    }()

    /// How tall a cell's label is with this text, placed this wide: its frame, which the text
    /// wraps in, is 2 points wider each side. (Measured without them, some rows had a line to spare.)
    static func textHeight(_ text: String, width: CGFloat, font: NSFont) -> CGFloat {
        let label = measuringLabel
        if label.font != font { label.font = font }
        label.stringValue = text
        let insets = label.alignmentRectInsets
        return ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width + insets.left + insets.right, height: .greatestFiniteMagnitude)).height ?? 0)
    }

    /// How tall a cell's label is with a line of text.
    static func lineHeight(_ font: NSFont) -> CGFloat {
        textHeight("X", width: 1000, font: font)
    }
}

/// A scroll view that never scrolls: the table is as tall as its rows, and the note scrolls
/// when the pointer is over it.
final class PassThroughScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    /// Whether it scrolls sideways itself, when what it holds is wider than it (a list note's
    /// table): a scroll that's more sideways than up or down, it keeps; the rest go to the note.
    var scrollsSideways = false
    /// For the scroll under way: whether it's sideways, once known.
    private var isSideways: Bool?

    /// Straight to the note's own scroll view, the next one out. Through the responder chain,
    /// each event went by way of SwiftUI's view that holds the list, which handled it as its
    /// own on the way.
    override func scrollWheel(with event: NSEvent) {
        if scrollsSideways {
            // A trackpad's scroll is decided by its first movement, and stays so through its
            // momentum; a mouse wheel's, a step at a time.
            let isGesture = !event.phase.isEmpty || !event.momentumPhase.isEmpty
            if !isGesture || event.phase.contains(.began) || event.phase.contains(.mayBegin) { isSideways = nil }
            if isSideways == nil, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
                let wider = ((documentView as? NSTableView)?.columnsWidth ?? 0) > roomForColumns + 0.5
                isSideways = wider && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            }
            if isSideways == true { return super.scrollWheel(with: event) }
        }
        var view = superview
        while let current = view, !(current is NSScrollView) { view = current.superview }
        if let outer = view { outer.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    /// How far the heading row is held down over the rows, so it stays in sight as the note
    /// scrolls (a list note's; see `ListStick`).
    var stickOffset: CGFloat = 0 {
        didSet { if stickOffset != oldValue { placeHeadings() } }
    }
    /// The height of the bar above the table, held down with the heading row: the blur
    /// reaches under it too.
    var stuckBarHeight: CGFloat = 0 {
        didSet { if stuckBarHeight != oldValue { placeHeadings() } }
    }
    /// Under the bar and heading row while they're held down: blurs the rows.
    private lazy var backdrop = ListBackdrop()

    override func tile() {
        super.tile()
        placeHeadings()
    }

    /// Moves the heading row down from the top by `stickOffset`, over the rows.
    private func placeHeadings() {
        guard let header = (documentView as? NSTableView)?.headerView, let clip = header.superview as? NSClipView,
              clip !== contentView, clip.superview === self else { return }
        if clip.drawsBackground { clip.drawsBackground = false }
        var frame = clip.frame
        frame.origin.y = isFlipped ? stickOffset : bounds.height - frame.height - stickOffset
        if clip.frame != frame { clip.frame = frame }
        // The blur, over the rows, from the top of the bar held down (where it's over the
        // table) to the foot of the heading row; none until they're held down.
        if stickOffset > 0 {
            let top = max(0, stickOffset - stuckBarHeight), bottom = stickOffset + frame.height
            let rect = NSRect(x: 0, y: isFlipped ? top : bounds.height - bottom, width: bounds.width, height: bottom - top)
            if backdrop.superview !== self { addSubview(backdrop, positioned: .above, relativeTo: contentView) }
            if backdrop.frame != rect { backdrop.frame = rect }
        } else if backdrop.superview != nil {
            backdrop.removeFromSuperview()
        }
        // The headings over the blur, the blur over the rows.
        if let index = subviews.firstIndex(of: clip), let content = subviews.firstIndex(of: contentView), index < content {
            addSubview(clip, positioned: .above, relativeTo: contentView)
        }
        if backdrop.superview === self, let index = subviews.firstIndex(of: clip), let below = subviews.firstIndex(of: backdrop), index < below {
            addSubview(clip, positioned: .above, relativeTo: backdrop)
        }
    }
}

/// What a list note's bar and heading row are drawn on, held over the rows as the note
/// scrolls: the rows under them blurred and washed with the note's colour, exactly as the
/// note's bars do the text under them (`edgeBlur` in `MarkdownTextView`), so all three read as
/// one. Built as that is: a view over the rows' clip view, its sibling, since a background
/// filter blurs only what's behind it in its own superview.
final class ListBackdrop: NSView {
    /// The colour washed over the blur, as the note's bars have it.
    static var wash: NSColor { NSColor.pointPage.withAlphaComponent(BarEdgeScrollView.edgeWashOpacity) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.masksToBounds = true // Otherwise the filter reaches the whole page.
        backgroundFilters = BarEdgeScrollView.edgeBlurFilters()
        NotificationCenter.default.addObserver(self, selector: #selector(edgeLookChanged), name: BarEdgeScrollView.edgeLookChanged, object: nil)
    }

    @objc private func edgeLookChanged() {
        backgroundFilters = BarEdgeScrollView.edgeBlurFilters()
        needsDisplay = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Self.wash.cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Behind what a page of Point's own scrolls (a tag's): draws its top as a note's is drawn, blurred
/// under the window's bars with a line at their foot, once it's scrolled beneath them. (SwiftUI's
/// own edge effect leaves the tables sharp there.)
struct PageTopEdge: NSViewRepresentable {
    func makeNSView(context: Context) -> EdgeView { EdgeView() }
    func updateNSView(_ view: EdgeView, context: Context) { view.update() }

    final class EdgeView: NSView {
        private let blur = ListBackdrop(), line = NSBox()
        private weak var observedClip: NSClipView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            observedClip = nil
            guard window != nil, let clip = enclosingScrollView?.contentView else {
                blur.removeFromSuperview(); line.removeFromSuperview()
                return
            }
            observedClip = clip
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: name, object: clip)
            }
            update()
        }

        @objc private func scrolled() { update() }

        func update() {
            guard let clip = observedClip, let scroll = clip.superview as? NSScrollView else { return }
            let height = scroll.contentInsets.top, isUnder = height > 0 && clip.bounds.minY > -height + 0.5
            if blur.isHidden == isUnder { (blur.isHidden, line.isHidden) = (!isUnder, !isUnder) }
            guard isUnder else { return }
            if blur.superview !== scroll {
                line.boxType = .custom
                (line.borderWidth, line.fillColor) = (0, .separatorColor)
                scroll.addSubview(blur, positioned: .above, relativeTo: clip)
                scroll.addSubview(line, positioned: .above, relativeTo: blur)
            }
            let pixel = 1 / (window?.backingScaleFactor ?? 2)
            func strip(from top: CGFloat, height: CGFloat) -> NSRect {
                NSRect(x: 0, y: scroll.isFlipped ? top : scroll.bounds.height - top - height, width: scroll.bounds.width, height: height)
            }
            let over = strip(from: 0, height: height), under = strip(from: height - pixel, height: pixel)
            if blur.frame != over { blur.frame = over }
            if line.frame != under { line.frame = under }
        }
    }
}

/// Keeps a list note's bar and heading row in sight as the note scrolls: held at the top of
/// the note's view, under its bars, until the table's last row comes up under them, when they
/// go on up with it. Set by `ListStickAnchor` from the note's scrolling; the bar is moved by
/// SwiftUI, the heading row by the table's scroll view, directly, so scrolling lays nothing
/// out again.
@MainActor final class ListStick: ObservableObject {
    @Published private(set) var offset: CGFloat = 0
    weak var tableScroll: PassThroughScrollView? {
        didSet { tableScroll?.stickOffset = offset }
    }
    fileprivate weak var anchor: ListStickAnchor.AnchorView?

    /// The list moved in the note, without the note scrolling: works it out again, once it's in place.
    func moved() {
        DispatchQueue.main.async { [weak self] in self?.anchor?.update() }
    }

    func set(_ value: CGFloat) {
        guard abs(value - offset) > 0.01 else { return }
        offset = value
        tableScroll?.stickOffset = value
    }
}

/// Behind a list note's bar and table, the height of both: where they are in the note, and
/// so how far the bar and heading row are held down (see `ListStick`), as the note scrolls.
struct ListStickAnchor: NSViewRepresentable {
    let stick: ListStick
    /// The room above the bar's top line.
    let gap: CGFloat
    /// What isn't the rows: the room above, the bar, the heading row, and anything under
    /// the rows (Show more). Once the rows are past, the bar and headings go with them.
    let reserved: CGFloat

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.stick = stick
        stick.anchor = view
        view.gap = gap
        view.reserved = reserved
        view.update()
    }

    final class AnchorView: NSView {
        weak var stick: ListStick?
        var gap: CGFloat = 0
        var reserved: CGFloat = 0
        private weak var observedClip: NSClipView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil { stopObserving() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            observe()
            update()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            update()
        }

        private func observe() {
            guard let clip = enclosingScrollView?.contentView, clip !== observedClip else { return }
            stopObserving()
            observedClip = clip
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.frameDidChangeNotification, object: clip)
        }

        private func stopObserving() {
            guard let clip = observedClip else { return }
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: clip)
            observedClip = nil
        }

        @objc private func scrolled() { update() }

        /// Holds the bar's top line on the line under the note's bars (the top of its view,
        /// past their inset), once it's scrolled up to it; never past the last row.
        func update() {
            guard let stick, window != nil, let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let rect = convert(bounds, to: document)
            let top = document.isFlipped ? rect.minY : document.bounds.height - rect.maxY
            let pixel = 1 / (window?.backingScaleFactor ?? 2)
            let visibleTop = scroll.contentView.bounds.minY + scroll.contentInsets.top
            let wanted = visibleTop - pixel - (top + gap)
            // Not rounded: the list may start between points, and the bar's lines are to be on the
            // pixels the notes list's are.
            stick.set(min(max(wanted, 0), max(rect.height - reserved, 0)))
        }
    }
}

/// A list note's headings: each the size of the bar's text, in line with its column's text,
/// with an arrow by the one it's sorted by; no fill and no lines between them, a line under
/// them as far as the columns go, as dark as the bar's.
final class ListHeaderView: NSTableHeaderView {
    /// Clear: held down over the rows as the note scrolls, it's drawn over the table's
    /// `ListBackdrop`, which blurs them.
    override var isOpaque: Bool { false }

    /// The heading under the pointer, shaded as the bar's buttons are, and the one pressed,
    /// darker; -1 for none. Only a heading that sorts.
    private var hoveredColumn = -1 {
        didSet { if hoveredColumn != oldValue { needsDisplay = true } }
    }
    /// Whether the line under it goes right across, past its last column: in a note's outline.
    var fillsWidth = false
    private var pressedColumn = -1 {
        didSet { if pressedColumn != oldValue { needsDisplay = true } }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["listHover"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: ["listHover": true]))
    }

    /// The sortable heading whose shade is at a point in the window, or -1: over its text,
    /// not anywhere in its column.
    private func sortableColumn(at locationInWindow: NSPoint) -> Int {
        guard let table = tableView else { return -1 }
        let point = convert(locationInWindow, from: nil)
        let index = column(at: point)
        guard table.tableColumns.indices.contains(index), table.tableColumns[index].sortDescriptorPrototype != nil,
              let cell = table.tableColumns[index].headerCell as? ListHeaderCell,
              cell.shadeRect(withFrame: headerRect(ofColumn: index)).contains(point) else { return -1 }
        return index
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        hoveredColumn = sortableColumn(at: event.locationInWindow)
        if hoveredColumn >= 0 { NSCursor.pointingHand.set() }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        hoveredColumn = sortableColumn(at: event.locationInWindow)
        if hoveredColumn >= 0 { NSCursor.pointingHand.set() }
    }

    /// A pointing hand over each sortable heading's shade, as over the rows.
    override func resetCursorRects() {
        super.resetCursorRects()
        guard let table = tableView else { return }
        for (index, column) in table.tableColumns.enumerated() where column.sortDescriptorPrototype != nil {
            guard let cell = column.headerCell as? ListHeaderCell else { continue }
            let rect = cell.shadeRect(withFrame: headerRect(ofColumn: index)).intersection(visibleRect)
            if !rect.isNull, !rect.isEmpty { addCursorRect(rect, cursor: .pointingHand) }
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoveredColumn = -1
    }

    override func mouseDown(with event: NSEvent) {
        // A click beside a heading's text, outside its shade, doesn't sort; an edge is still
        // dragged to resize, and a heading to move it.
        if sortableColumn(at: event.locationInWindow) < 0, isSortClick(event) { return }
        // Shaded darker while the button's down: AppKit's own tracking (to sort, move or
        // resize) runs until it's let go.
        pressedColumn = sortableColumn(at: event.locationInWindow)
        if pressedColumn >= 0 { display() }
        super.mouseDown(with: event)
        pressedColumn = -1
        hoveredColumn = window.map { sortableColumn(at: $0.mouseLocationOutsideOfEventStream) } ?? -1
    }

    /// Whether a press here would sort (if let go without moving): not on a column's edge,
    /// where it resizes, nor dragged, where it moves the column. Watches the press until
    /// it's let go or moves; one that moves is passed on to AppKit, to move the column.
    private func isSortClick(_ event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        let index = column(at: point)
        guard let table = tableView, table.tableColumns.indices.contains(index) else { return false }
        let rect = headerRect(ofColumn: index)
        // Near an edge: AppKit's resizing.
        if point.x - rect.minX < 4 || rect.maxX - point.x < 4 { return false }
        guard let window else { return true }
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp { return true }
            let moved = convert(next.locationInWindow, from: nil)
            if abs(moved.x - point.x) > 3 || abs(moved.y - point.y) > 3 {
                // A drag: AppKit moves the column, from where it was pressed.
                window.postEvent(next, atStart: true)
                super.mouseDown(with: event)
                return true
            }
        }
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let table = tableView else { return }
        for (index, column) in table.tableColumns.enumerated() {
            var rect = headerRect(ofColumn: index)
            if index == draggedColumn { rect.origin.x += draggedDistance }
            if let cell = column.headerCell as? ListHeaderCell {
                // Not while a column is dragged or resized: the shade would trail behind.
                let busy = draggedColumn >= 0 || resizedColumn >= 0
                cell.shade = busy ? nil : index == pressedColumn ? 0.12 : index == hoveredColumn && pressedColumn < 0 ? 0.07 : nil
            }
            column.headerCell.draw(withFrame: rect, in: self)
        }
        // The shades may have moved (a column resized, the sort's arrow moved): the hand with them.
        window?.invalidateCursorRects(for: self)
        ListTable.boundLineColor.setFill()
        let line = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: 0, y: bounds.maxY - line, width: fillsWidth ? bounds.width : min(table.columnsWidth, bounds.width), height: line).fill()
    }
}

/// A heading, drawn by `ListHeaderView`.
final class ListHeaderCell: NSTableHeaderCell {
    /// Its column's order, when the list is sorted by it: whether it's descending.
    var sortedDescending: Bool?
    /// How far its text is in from the column's edges: more at the row's ends.
    var leadingInset = ListTable.textInset, trailingInset = ListTable.textInset
    /// How dark its shade is, under the pointer or pressed (as the bar's buttons'); nil for none.
    var shade: CGFloat?
    private var headingFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    convenience init(textCell text: String, font: NSFont) {
        self.init(textCell: text)
        headingFont = font
    }

    /// Its arrow, when it's sorted by.
    private var arrowWidth: CGFloat? {
        sortedDescending.flatMap { descending in
            NSImage(systemSymbolName: descending ? "arrow.down" : "arrow.up", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: headingFont.pointSize * 0.75, weight: .semibold))?.size.width
        }
    }

    /// Where its shade goes, under the pointer: around its text and arrow, with the room and
    /// height a bar button has, kept inside its column. Also where the pointer counts as on it.
    func shadeRect(withFrame cellFrame: NSRect) -> NSRect {
        let size = (stringValue as NSString).size(withAttributes: [.font: headingFont])
        let x = cellFrame.minX + leadingInset
        let arrow = arrowWidth.map { $0 + 5 } ?? 0
        let room = max(cellFrame.maxX - trailingInset - x - arrow, 0)
        let end = x + min(ceil(size.width), room) + arrow
        let padding: CGFloat = 8
        let height = ListPanel.barShadeHeight(fontSize: headingFont.pointSize)
        let start = max(x - padding, cellFrame.minX)
        return NSRect(x: start, y: cellFrame.midY - height / 2, width: min(end + padding, cellFrame.maxX) - start, height: height)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        // The column it's sorted by is in the text's colour; the rest are greyed.
        let colour: NSColor = sortedDescending == nil ? .secondaryLabelColor : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: headingFont, .foregroundColor: colour, .paragraphStyle: paragraph]
        let text = stringValue as NSString
        let size = text.size(withAttributes: attributes)
        let arrow = sortedDescending.flatMap { descending in
            NSImage(systemSymbolName: descending ? "arrow.down" : "arrow.up", accessibilityDescription: descending ? "Descending" : "Ascending")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: headingFont.pointSize * 0.75, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [colour])))
        }
        let x = cellFrame.minX + leadingInset
        let room = max(cellFrame.maxX - trailingInset - x - (arrow.map { $0.size.width + 5 } ?? 0), 0)
        let textWidth = min(ceil(size.width), room)
        if let shade {
            NSColor.labelColor.withAlphaComponent(shade).setFill()
            NSBezierPath(roundedRect: shadeRect(withFrame: cellFrame), xRadius: ListPanel.barShadeCorner, yRadius: ListPanel.barShadeCorner).fill()
        }
        text.draw(with: NSRect(x: x, y: cellFrame.midY - size.height / 2, width: textWidth, height: ceil(size.height)),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        if let arrow {
            let rect = NSRect(x: x + textWidth + 5, y: cellFrame.midY - arrow.size.height / 2, width: arrow.size.width, height: arrow.size.height)
            arrow.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

extension NSScrollView {
    /// The width it shows its content in.
    var roomForColumns: CGFloat { contentSize.width }
}

extension NSTableView {
    /// Where its last column ends.
    var columnsWidth: CGFloat {
        numberOfColumns > 0 ? rect(ofColumn: numberOfColumns - 1).maxX : 0
    }
}
