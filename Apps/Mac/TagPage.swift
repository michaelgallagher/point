import AppKit
import EditorKit
import IndexKit
import SwiftUI
import VaultKit

/// A tag's page, made from the notes that have it: where it is among the others, what it's
/// about, the note that shares its name, the tags nested in it, the notes about it, and those
/// that only mention it, in tables as a list's are. Nothing's written in it: it's as up to date as the notes are.
struct TagPage: View {
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let tag: String
    let paneID: VaultModel.NotePane.ID
    /// How much of the page the see-through bar covers.
    let underBar: CGFloat

    @State private var isHeaderPointedAt = false
    private var scale: CGFloat { model.textScale }

    /// Where its tables are measured from, to be held in sight as it scrolls.
    nonisolated static let space = "tagPage"

    var body: some View {
        let content = store.notes(taggedWith: tag), children = store.topicTree.children(of: tag)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if !children.isEmpty { nested(children).padding(.top, 8) }
                    ForEach(content.named) { note in
                        NamedNoteCard(model: model, store: store, note: note, scale: scale) { model.openFromPage(note.id, inPane: paneID) }
                            .padding(.top, 14)
                    }
                }
                .padding(.leading, 5) // As a note's text is.
                .frame(maxWidth: store.textColumnWidth, alignment: .leading)
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity)
                tables(content, hasNested: !children.isEmpty)
            }
            .padding(.top, 10)
            .padding(.bottom, 60)
            .coordinateSpace(name: Self.space)
            .background(PageTopEdge())
        }
        // It scrolls beneath the bar, blurred there as a note is (see `PageTopEdge`).
        .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: underBar) }
        .background(Color(nsColor: .pointPage))
        #if DEBUG
        .onAppear { Trace.mark("page of #\(tag): \(content.named.count) named, \(children.count) nested, \(content.about.count) about, \(content.mentioning.count) mentioning") }
        #endif
    }

    // MARK: Its head

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            let path = store.topicTree.path(to: tag)
            PropertyFlow(spacing: 0) {
                if path.isEmpty {
                    PageWord(text: "Tags", help: "Show all the tags") { model.showTags() }
                }
                ForEach(Array(path.enumerated()), id: \.offset) { index, name in
                    HStack(spacing: 0) {
                        if index > 0 { Text("›").foregroundStyle(.tertiary).padding(.horizontal, 1) }
                        PageWord(text: name, help: "Open “\(name)”") { model.openFromPage(model.pageID(ofTag: name), inPane: paneID) }
                    }
                }
            }
            .font(PanePath.font)
            .padding(.leading, -PanePath.padding)
            let size = LightLook.now.titleSize(in: store) * scale
            HStack(alignment: .firstTextBaseline, spacing: size * 0.3) {
                Image(systemName: "tag").font(.system(size: size * 0.8, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(tag).font(.system(size: size, weight: .semibold)).textSelection(.enabled)
            }
            TagDescription(model: model, store: store, tag: tag, isAskedFor: isHeaderPointedAt)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { isHeaderPointedAt = $0 }
    }

    // MARK: What's in it

    private func nested(_ children: [String]) -> some View {
        let counts = store.topicCounts
        return PropertyFlow(spacing: 6) {
            ForEach(children, id: \.self) { child in
                NestedTag(name: child, count: store.knowsTags ? counts[child.lowercased()] ?? 0 : nil) { model.openFromPage(model.pageID(ofTag: child), inPane: paneID) }
                    .contextMenu {
                        Button("Open in New Tab") { model.newTab(noteID: model.pageID(ofTag: child)) }
                        Button("Open to the Side") { model.openToTheSide(model.pageID(ofTag: child)) }
                    }
            }
        }
    }

    /// The notes about it, then those that only mention it: a table each, or one if there's
    /// only the one kind.
    @ViewBuilder private func tables(_ content: TagNotes, hasNested: Bool) -> some View {
        if !store.knowsTags {
            saying("Reading your notes…")
        } else {
            if !content.about.isEmpty {
                TagTable(kind: .tagged, tag: tag, notes: content.about, nested: hasNested ? content.nested : nil, makesNotes: true, model: model, store: store, paneID: paneID)
                    .padding(.top, 14)
            }
            if !content.mentioning.isEmpty {
                TagTable(kind: .mentions, tag: tag, notes: content.mentioning, nested: nil, makesNotes: content.about.isEmpty, model: model, store: store, paneID: paneID)
                    .padding(.top, content.about.isEmpty ? 14 : 26)
            }
            if content.about.isEmpty, content.mentioning.isEmpty { saying("No notes yet") }
        }
    }

    private func saying(_ text: String) -> some View {
        Text(text).font(.system(size: 13 * scale)).foregroundStyle(.secondary).padding(.leading, ListTable.edgeInset).padding(.top, 26)
    }
}

/// Some of a tag's notes, as a list note's are shown: a bar with what they are, how many, their
/// order and columns, over a table across the whole pane, the bar and the table's headings held
/// in sight as the page scrolls. Its columns are the same on every tag's page; its order is
/// the page's own, newest first to begin with.
private struct TagTable: View {
    enum Kind: String { case tagged, mentions }
    let kind: Kind
    let tag: String
    /// Newest first.
    let notes: [Note]
    /// Which nested tags they're here by; nil if the tag has none.
    let nested: [Note.ID: String]?
    let makesNotes: Bool
    let model: VaultModel
    @ObservedObject var store: VaultStore
    let paneID: VaultModel.NotePane.ID

    @AppStorage private var savedColumns: String
    @State private var sort = NoteQuery.Sort(.modified, descending: true)
    @State private var limit: Int
    @State private var height: CGFloat = ListTable.headerHeight
    /// Property values, from the index, and what's said where the tag's mentioned.
    @State private var values: [Note.ID: [String: [String]]] = [:]
    @State private var lines: [Note.ID: String] = [:]
    /// (Not watched: only the bar moves as the page scrolls.)
    @State private var stick = ListStick()
    @State private var order = Order()
    @Environment(\.pixelLength) private var pixelLength

    private static let nestedColumn = "nested tag", lineColumn = "where it’s mentioned"

    init(kind: Kind, tag: String, notes: [Note], nested: [Note.ID: String]?, makesNotes: Bool, model: VaultModel, store: VaultStore, paneID: VaultModel.NotePane.ID) {
        (self.kind, self.tag, self.notes, self.nested, self.makesNotes, self.model, self.store, self.paneID) = (kind, tag, notes, nested, makesNotes, model, store, paneID)
        let first = kind == .tagged ? [Self.nestedColumn, store.kinds.property, "date edited"] : [Self.lineColumn, "date edited"]
        _savedColumns = AppStorage(wrappedValue: first.joined(separator: "\n"), "tagPageColumns." + kind.rawValue)
        // The tagged stop sooner than a list's do, to keep the mentions near.
        _limit = State(initialValue: kind == .tagged ? 10 : 50)
    }

    /// Every column chosen, and those that show here: with no nested tags, there's none to say.
    private var chosen: [String] { savedColumns.split(separator: "\n").map(String.init) }
    private var columns: [String] { nested == nil ? chosen.filter { $0 != Self.nestedColumn } : chosen }
    private var ownColumns: [String] { kind == .mentions ? [Self.lineColumn] : nested == nil ? [] : [Self.nestedColumn] }

    /// The list its bar's menus change.
    private var list: ListDefinition { ListDefinition(tags: [tag], sort: [sort], columns: columns) }

    private func write(_ changed: ListDefinition) {
        if let first = changed.sort.first, first != sort { sort = first }
        guard changed.columns != columns else { return }
        // A column that's only out of sight here is kept for the pages that show it.
        let hidden = chosen.filter { !columns.contains($0) }
        savedColumns = (hidden + changed.columns).joined(separator: "\n")
    }

    var body: some View {
        let fontSize = (CGFloat(store.noteTypography.bodySize) * CGFloat(model.textScale)).rounded()
        let barFontSize = ListPanel.barFontSize(scale: model.textScale)
        let metrics = ListTable.Metrics.page(fontSize: fontSize, headingSize: barFontSize)
        let columns = columns, list = list
        let sorted = order.of(notes, by: sort, key: .init(version: store.listVersion, sort: sort, values: sortsByProperty ? values : [:], lines: sortsByLine ? lines : [:])) { text(of: $0, for: $1) }
        let shown = Array(sorted.prefix(rowsShown(of: sorted.count, limit: limit)))
        VStack(alignment: .leading, spacing: 0) {
            ListPanel.StuckBar(stick: stick) {
                ListFilters(list: list, listID: listID, model: model, store: store, write: write,
                            page: .init(part: .bar, count: notes.count, barHeight: metrics.headerHeight, fontSize: barFontSize,
                                        newNote: makesNotes ? ("New note", { model.createNote(for: ListDefinition(tags: [tag])) }) : nil,
                                        heading: kind == .tagged ? "Tagged" : "Mentions", ownColumns: ownColumns))
            }
            .zIndex(1)
            ListTable(columns: columns,
                      rows: shown.map { note in ListTable.Row(id: note.id, title: note.title, cells: columns.map { text(of: $0, for: note) }) },
                      sort: sort, wraps: false, listID: listID, height: $height,
                      open: { id, destination in
                          if destination == .here { model.openFromPage(id, inPane: paneID) } else { model.open(id, inPane: paneID, as: destination) }
                      },
                      sortBy: { column, descending in
                          sort = NoteQuery.Sort(column == ListTable.titleID ? .field(.title) : ListDefinition.field(named: column).map { .field($0) } ?? .property(column), descending: descending)
                      },
                      reorder: { columns in var changed = list; changed.columns = columns; write(changed) },
                      pageFontSize: fontSize, pageHeadingSize: barFontSize,
                      flexible: kind == .mentions && columns.contains(Self.lineColumn) ? Self.lineColumn : ListTable.titleID,
                      emphasis: kind == .mentions ? "#" + tag : nil,
                      stick: stick, firstWidths: [ListTable.titleID: 280, store.kinds.property: 120, "date edited": 130, "date created": 130])
                .frame(height: height)
            if notes.count > shown.count {
                Button("Show \(min(notes.count - shown.count, 200).formatted()) more") { limit += 200 }
                    .buttonStyle(.link)
                    .font(.callout)
                    .frame(height: ListResults.moreHeight)
                    .padding(.leading, ListTable.edgeInset)
            }
        }
        .background(ListStickAnchor(stick: stick, gap: ListFilters.barGap,
                                    reserved: ListFilters.barGap + metrics.headerHeight + pixelLength + metrics.headerHeight
                                        + (notes.count > shown.count ? ListResults.moreHeight : 0)))
        // What's above it changed height, which the anchor isn't told of.
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(TagPage.space)).minY } action: { _ in stick.moved() }
        .task(id: Wanted(names: properties, ids: sortsByProperty ? notes.map(\.id) : shown.map(\.id), generation: store.indexGeneration)) {
            guard !properties.isEmpty else { return }
            values = await store.propertyValues(properties, of: sortsByProperty ? notes.map(\.id) : shown.map(\.id))
        }
        .task(id: Wanted(names: columns.contains(Self.lineColumn) || sortsByLine ? [Self.lineColumn] : [], ids: sortsByLine ? notes.map(\.id) : shown.map(\.id), generation: store.listVersion)) {
            guard columns.contains(Self.lineColumn) || sortsByLine else { return }
            var read = lines
            for note in sortsByLine ? notes : shown {
                read[note.id] = await NoteLines.shared.line(of: note, tag: tag)
                if Task.isCancelled { return }
            }
            if read != lines { lines = read }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugMoreRows"))) { _ in limit += 200 }
        #endif
    }

    /// By which its columns' widths are remembered: the same on every tag's page.
    private var listID: String { "tag page: " + kind.rawValue }

    private var sortedColumn: String? { if case .property(let name) = sort.key { name } else { nil } }
    private var sortsByLine: Bool { sortedColumn == Self.lineColumn }
    private var sortsByProperty: Bool { sortedColumn.map { $0 != Self.lineColumn && $0 != Self.nestedColumn } ?? false }
    /// The columns, and the order, that are notes' properties.
    private var properties: [String] {
        (columns + [sortedColumn].compactMap { $0 }).filter { $0 != Self.lineColumn && $0 != Self.nestedColumn && ListDefinition.field(named: $0) == nil }
    }

    private func text(of column: String, for note: Note) -> String {
        switch column {
        case Self.nestedColumn: nested?[note.id] ?? ""
        case Self.lineColumn: lines[note.id] ?? ""
        default: ListResults.value(of: column, for: note, values: values, store: store, keepsLinks: false)
        }
    }

    private struct Wanted: Equatable {
        let names: [String], ids: [Note.ID], generation: Int
    }

    /// The notes in order, kept while nothing they're ordered by changes: the page is drawn
    /// again for much else.
    private final class Order {
        struct Key: Equatable {
            let version: Int, sort: NoteQuery.Sort, values: [Note.ID: [String: [String]]], lines: [Note.ID: String]
        }
        private var key: Key?, notes: [Note] = []

        /// Those with nothing to sort by come last; ones that are the same stay as they came.
        func of(_ found: [Note], by sort: NoteQuery.Sort, key: Key, text: (String, Note) -> String) -> [Note] {
            if key == self.key, notes.count == found.count { return notes }
            self.key = key
            switch sort.key {
            case .field(.modified): notes = found.sorted { sort.descending ? $0.modified > $1.modified : $0.modified < $1.modified }
            case .field(.created): notes = found.sorted { sort.descending ? $0.created > $1.created : $0.created < $1.created }
            default:
                let column = if case .property(let name) = sort.key { name } else if case .field(let field) = sort.key { ListDefinition.name(of: field) } else { "title" }
                let known = found.enumerated().map { (at: $0.offset, note: $0.element, text: text(column, $0.element)) }
                notes = known.sorted { a, b in
                    if a.text.isEmpty != b.text.isEmpty { return b.text.isEmpty }
                    let order = a.text.localizedStandardCompare(b.text)
                    return order == .orderedSame ? a.at < b.at : order == (sort.descending ? .orderedDescending : .orderedAscending)
                }.map(\.note)
            }
            return notes
        }
    }
}

/// The note that shares the tag's name, before the rest: what it is, and how it starts.
private struct NamedNoteCard: View {
    let model: VaultModel
    let store: VaultStore
    let note: Note
    let scale: CGFloat
    let open: () -> Void
    @State private var opening = ""
    @State private var isHovering = false

    private var what: String {
        let folder = FolderTree.folder(of: note.id), place = folder.isEmpty ? "" : "in " + (folder as NSString).lastPathComponent
        let parts = [store.typesByNote[note.id] ?? "", place].filter { !$0.isEmpty }.joined(separator: ", ")
        return parts.isEmpty ? "" : parts.prefix(1).uppercased() + parts.dropFirst() + ". "
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title).font(.system(size: 14 * scale, weight: .semibold)).lineLimit(1)
                Text(what + opening).font(.system(size: 13 * scale)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(isHovering ? 0.03 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Open in New Tab") { model.newTab(noteID: note.id) }
            Button("Open to the Side") { model.openToTheSide(note.id) }
        }
        .task(id: note.modified) { opening = await NoteLines.shared.line(of: note, tag: nil) ?? "" }
    }
}

/// A tag nested in this one: a chip, as in a note's header, with how many notes are in it.
private struct NestedTag: View {
    let name: String
    /// Nil until it's known.
    let count: Int?
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(name).lineLimit(1).truncationMode(.tail)
                if let count { Text(count.formatted()).monospacedDigit().opacity(0.7) }
            }
            .offset(y: LightLook.now.isOneShape ? -PaneTab.titleRaise : 0)
            .font(.system(size: 12))
            .foregroundStyle(TagChip.tint)
            .padding(.horizontal, TagChip.textInset)
            .frame(height: TagChip.height)
            .frame(maxWidth: 260)
            .fixedSize()
            .background { ChipFace(isLit: isHovering, isTag: true) }
            .contentShape(ChipShape.tag)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Open “\(name)”")
    }
}

/// Words to click above a page's title, shaded on hover, as a folder's in a note's path.
private struct PageWord: View {
    let text: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .padding(.horizontal, PanePath.padding)
                .frame(height: 22)
                .background(Color.primary.opacity(isHovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: chipCorner(5), style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
    }
}

/// What a tag's about, kept with where it is (`TopicTree`), edited in place.
private struct TagDescription: View {
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let tag: String
    /// While the page's head is pointed at, one with none asks for it, faintly. (Its line is
    /// always there, so nothing moves as it shows.)
    let isAskedFor: Bool
    @State private var draft = ""
    @FocusState private var isWriting: Bool

    private var isEmpty: Bool { draft.isEmpty && saved.isEmpty && !isWriting }
    private var saved: String { store.topicTree.description(of: tag) ?? "" }

    var body: some View {
        TextField("Add a description", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: store.noteTypography.bodySize * model.textScale))
            .foregroundStyle(.secondary)
            .focused($isWriting)
            .opacity(isEmpty && !isAskedFor ? 0 : 1)
            // Room around it, all of it to click. (The same with nothing written, so the page
            // doesn't move as it's begun.)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .onTapGesture { isWriting = true }
            .onSubmit { isWriting = false }
            .onExitCommand { draft = saved; isWriting = false }
            .onChange(of: model.describing) { _, page in if page == Subject.tag(tag).pageID { isWriting = true } }
            .onAppear {
                draft = saved
                if model.describing == Subject.tag(tag).pageID { DispatchQueue.main.async { isWriting = true } }
            }
            .onChange(of: saved) { old, new in if !isWriting || draft == old { draft = new } }
            .onChange(of: isWriting) { _, writing in
                // Begun from beside it or a menu: at the end, not with all of it selected to be
                // typed over. (A click in the text has put the cursor there already.)
                guard !writing else {
                    DispatchQueue.main.async {
                        guard let text = model.window?.firstResponder as? NSTextView, text.isFieldEditor, text.selectedRange().length > 0 else { return }
                        text.moveToEndOfDocument(nil)
                    }
                    return
                }
                save()
                if model.describing == Subject.tag(tag).pageID { model.describing = nil }
            }
            .onDisappear(perform: save)
    }

    private func save() {
        guard draft.trimmingCharacters(in: .whitespacesAndNewlines) != saved else { return }
        store.changeTopics("Couldn’t save the description") { $0.describe(tag, as: draft) }
    }
}

/// Lines read from notes' files for the pages that quote them, away from the main thread, and
/// kept while the note stays as it was.
actor NoteLines {
    static let shared = NoteLines()
    private var known: [String: (modified: Date, line: String?)] = [:]

    /// What a note says where it has a tag, or for none, how it starts.
    func line(of note: Note, tag: String?) -> String? {
        let key = (tag ?? "").lowercased() + "\n" + note.id
        if let found = known[key], found.modified == note.modified { return found.line }
        // (One still in iCloud isn't fetched for this.)
        guard note.isDownloaded, let text = try? NoteReader.read(contentsOf: note.url) else { return nil }
        let line = tag.map { TagMentions.line(with: $0, in: text) } ?? TagMentions.opening(of: text)
        known[key] = (note.modified, line)
        return line
    }
}
