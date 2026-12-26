import AppKit
import IndexKit
import SwiftUI
import VaultKit

/// A tag's page, made from the notes that have it: where it is among the others, what it's
/// about, the note that shares its name, the tags nested in it, the notes about it, and those
/// that only mention it. Nothing's written in it: it's as up to date as the notes are.
struct TagPage: View {
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let tag: String
    let paneID: VaultModel.NotePane.ID
    /// How much of the page the see-through bar covers.
    let underBar: CGFloat

    @State private var width: CGFloat = 0
    /// How many rows show, once more are asked for.
    @State private var showsAllNotes = false
    @State private var showsAllMentions = false
    /// Whether the mentions show: nil until it's said, for Point's own idea.
    @State private var opensMentions: Bool?
    @State private var sort = TagTable.Sort()
    @State private var isHeaderPointedAt = false

    private static let folded = 10, foldedMentions = 5
    private var scale: CGFloat { model.textScale }
    /// Too narrow for the table's middle columns.
    private var isNarrow: Bool { width > 0 && width < 520 }

    var body: some View {
        let content = store.notes(taggedWith: tag), children = store.topicTree.children(of: tag)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(content.named) { note in
                    NamedNoteCard(model: model, store: store, note: note, scale: scale) { model.openFromPage(note.id, inPane: paneID) }
                        .padding(.top, 14)
                }
                if !children.isEmpty { nested(children).padding(.top, 26) }
                notes(content, hasNested: !children.isEmpty).padding(.top, 26)
                if !content.mentioning.isEmpty { mentions(content).padding(.top, 26) }
            }
            .padding(.leading, 5) // As a note's text is.
            .frame(maxWidth: store.textColumnWidth, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 10)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity)
        }
        .modifier(UnderBar(height: underBar))
        .background(Color(nsColor: .textBackgroundColor))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugMoreRows"))) { _ in (showsAllNotes, opensMentions) = (true, true) }
        .onAppear { Trace.mark("page of #\(tag): \(content.named.count) named, \(children.count) nested, \(content.about.count) about, \(content.mentioning.count) mentioning") }
        #endif
    }

    /// The page scrolls beneath the bar, blurred there as a note is.
    private struct UnderBar: ViewModifier {
        let height: CGFloat
        func body(content: Content) -> some View {
            if #available(macOS 26, *), height > 0 {
                content
                    .safeAreaBar(edge: .top, spacing: 0) { Color.clear.frame(height: height) }
                    .scrollEdgeEffectStyle(.soft, for: .top)
            } else {
                content.padding(.top, height)
            }
        }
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
            let size = LightLook.now.titleSize(for: store.noteTypography) * scale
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
        let counts = store.topicCounts, columns = isNarrow ? 2 : 3
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Nested tags", scale: scale)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: columns), alignment: .leading, spacing: 0) {
                ForEach(children, id: \.self) { child in
                    NestedTag(name: child, count: store.knowsTags ? counts[child.lowercased()] ?? 0 : nil, scale: scale) { model.openFromPage(model.pageID(ofTag: child), inPane: paneID) }
                        .contextMenu { opening(model.pageID(ofTag: child)) }
                }
            }
            .padding(.top, 5)
        }
    }

    private func notes(_ content: TagNotes, hasNested: Bool) -> some View {
        let rows = sort.sorted(content.about, nested: content.nested, types: store.typesByNote)
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Notes", count: rows.isEmpty ? nil : rows.count, scale: scale)
            if !store.knowsTags {
                Text("Reading your notes…").font(.system(size: 13 * scale)).foregroundStyle(.secondary).padding(.top, 9)
            } else if rows.isEmpty {
                Text(content.mentioning.isEmpty ? "No notes yet" : "No notes have this tag in their properties")
                    .font(.system(size: 13 * scale)).foregroundStyle(.secondary).padding(.top, 9)
            } else {
                TagTable(rows: showsAllNotes ? rows : Array(rows.prefix(rowsShown(of: rows.count, limit: Self.folded))), nested: hasNested && !isNarrow ? content.nested : nil,
                         types: isNarrow ? nil : store.typesByNote, sort: $sort, scale: scale,
                         open: { model.openFromPage($0, inPane: paneID) }, menu: opening)
                more(rows.count, folded: Self.folded, shows: $showsAllNotes)
            }
        }
    }

    private func mentions(_ content: TagNotes) -> some View {
        // They're most of what there is of a tag that's mentioned more than it's used.
        let isOpen = opensMentions ?? (content.mentioning.count > content.about.count)
        let notes = showsAllMentions ? content.mentioning : Array(content.mentioning.prefix(rowsShown(of: content.mentioning.count, limit: Self.foldedMentions)))
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Mentioned in", count: content.mentioning.count, scale: scale, isOpen: isOpen) { opensMentions = !isOpen }
            if isOpen {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(notes) { note in
                        MentionRow(note: note, tag: tag, scale: scale) { model.openFromPage(note.id, inPane: paneID) }
                            .contextMenu { opening(note.id) }
                    }
                }
                .padding(.top, 4)
                more(content.mentioning.count, folded: Self.foldedMentions, shows: $showsAllMentions)
            }
        }
    }

    @ViewBuilder private func more(_ count: Int, folded: Int, shows: Binding<Bool>) -> some View {
        if count > rowsShown(of: count, limit: folded) {
            Button(shows.wrappedValue ? "Show fewer" : "Show all \(count.formatted())") { shows.wrappedValue.toggle() }
                .buttonStyle(.plain)
                .font(.system(size: 13 * scale))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 8)
        }
    }

    @ViewBuilder private func opening(_ id: Note.ID) -> some View {
        Button("Open in New Tab") { model.newTab(noteID: id) }
        Button("Open to the Side") { model.openToTheSide(id) }
    }
}

/// A section of the page: its name over a line, with how many are in it, and an arrow if it
/// folds.
private struct PageHeading: View {
    let title: String
    var count: Int?
    let scale: CGFloat
    var isOpen: Bool?
    var toggle: (() -> Void)?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 14 * scale, weight: .semibold))
                if let isOpen {
                    Image(systemName: "chevron.right").font(.system(size: 9 * scale, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                Spacer(minLength: 8)
                if let count { Text(count.formatted()).font(.system(size: 12 * scale)).foregroundStyle(.secondary).monospacedDigit() }
            }
            .contentShape(Rectangle())
            .onTapGesture { toggle?() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(toggle == nil ? .isHeader : [.isHeader, .isButton])
            Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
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

private struct NestedTag: View {
    let name: String
    /// Nil until it's known.
    let count: Int?
    let scale: CGFloat
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(name).font(.system(size: 14 * scale)).lineLimit(1).underline(isHovering, color: .secondary)
                if let count { Text(count.formatted()).font(.system(size: 12 * scale)).foregroundStyle(.secondary).monospacedDigit() }
            }
            .frame(height: 27 * scale)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Open “\(name)”")
    }
}

/// The notes about a tag, a line each, in the order of the heading clicked.
private struct TagTable: View {
    struct Sort: Equatable {
        enum Key { case title, nested, type, edited }
        var key = Key.edited
        var descending = true

        /// Those with nothing to sort by come last; the rest as they came, newest first.
        func sorted(_ notes: [Note], nested: [Note.ID: String], types: [Note.ID: String]) -> [Note] {
            func byText(_ text: (Note) -> String) -> [Note] {
                let known = notes.enumerated().map { (at: $0.offset, note: $0.element, text: text($0.element)) }
                return known.sorted { a, b in
                    if a.text.isEmpty != b.text.isEmpty { return b.text.isEmpty }
                    let order = a.text.localizedStandardCompare(b.text)
                    return order == .orderedSame ? a.at < b.at : order == (descending ? .orderedDescending : .orderedAscending)
                }.map(\.note)
            }
            switch key {
            case .title: return byText(\.title)
            case .nested: return byText { nested[$0.id] ?? "" }
            case .type: return byText { types[$0.id] ?? "" }
            case .edited: return notes.sorted { descending ? $0.modified > $1.modified : $0.modified < $1.modified }
            }
        }
    }

    let rows: [Note]
    /// Nil to leave the column out.
    let nested: [Note.ID: String]?
    let types: [Note.ID: String]?
    @Binding var sort: Sort
    let scale: CGFloat
    let open: (Note.ID) -> Void
    let menu: (Note.ID) -> AnyView

    init<Menu: View>(rows: [Note], nested: [Note.ID: String]?, types: [Note.ID: String]?, sort: Binding<Sort>, scale: CGFloat,
                     open: @escaping (Note.ID) -> Void, @ViewBuilder menu: @escaping (Note.ID) -> Menu) {
        (self.rows, self.nested, self.types, _sort, self.scale, self.open) = (rows, nested, types, sort, scale, open)
        self.menu = { AnyView(menu($0)) }
    }

    var body: some View {
        VStack(spacing: 0) {
            line(title: heading("Title", .title), nested: heading("Nested tag", .nested), type: heading("Type", .type), edited: heading("Edited", .edited))
                .font(.system(size: 12 * scale))
                .frame(height: 30 * scale)
            LazyVStack(spacing: 0) {
                ForEach(rows) { note in
                    PageRow { open(note.id) } content: {
                        line(title: Text(note.title).font(.system(size: 14 * scale)).lineLimit(1).truncationMode(.tail),
                             nested: fact(nested?[note.id] ?? ""), type: fact(types?[note.id] ?? ""), edited: fact(PageDate.text(note.modified)))
                    }
                    .frame(height: 29 * scale)
                    .contextMenu { menu(note.id) }
                }
            }
        }
    }

    private func fact(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5 * scale)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
    }

    private func line(title: some View, nested nestedView: some View, type: some View, edited: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            title.frame(maxWidth: .infinity, alignment: .leading)
            if nested != nil { nestedView.frame(width: 112 * scale, alignment: .leading) }
            if types != nil { type.frame(width: 68 * scale, alignment: .leading) }
            edited.frame(width: 84 * scale, alignment: .trailing)
        }
    }

    private func heading(_ title: String, _ key: Sort.Key) -> some View {
        let isOn = sort.key == key
        return Button {
            sort = isOn ? Sort(key: key, descending: !sort.descending) : Sort(key: key, descending: key == .edited)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                // (Said only once it's other than newest first.)
                if isOn, sort != Sort() { Image(systemName: sort.descending ? "chevron.down" : "chevron.up").font(.system(size: 8 * scale, weight: .semibold)) }
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(title.lowercased())")
    }
}

/// A note that mentions the tag, with what it says there.
private struct MentionRow: View {
    let note: Note
    let tag: String
    let scale: CGFloat
    let open: () -> Void
    @State private var line: String?
    @State private var isRead = false

    var body: some View {
        PageRow(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(note.title).font(.system(size: 14 * scale)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(PageDate.text(note.modified)).font(.system(size: 12.5 * scale)).foregroundStyle(.secondary).monospacedDigit()
                }
                // (Its room's kept until it's read, so nothing moves.)
                if line != nil || !isRead { Text(line ?? " ").font(.system(size: 13 * scale)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.vertical, 5)
        }
        .task(id: note.modified) {
            line = await NoteLines.shared.line(of: note, tag: tag)
            isRead = true
        }
    }
}

/// A line of a page to click, shaded a little past its edges under the pointer.
private struct PageRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(Color.primary.opacity(isHovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: controlCorner(6), style: .continuous).inset(by: 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

private enum PageDate {
    private static let style = Date.FormatStyle.dateTime.day().month(.abbreviated).year()
    static func text(_ date: Date) -> String { date.formatted(style) }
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
