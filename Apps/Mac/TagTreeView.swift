import AppKit
import IndexKit
import SwiftUI
import VaultKit

/// What has a page made from the notes that name it: a tag, or a person. A tag's is Point's own
/// (`TagPage`), with nothing written in it. A person's is their note, with the notes with them
/// below its text; one with no note has a page too, until there's something to save in it (see
/// `VaultStore.pageNote`). Each opens in a tab by an ID of its own (`tag:service-design`).
enum Subject: Equatable {
    case tag(String), person(String)

    static let tagPrefix = "tag:", personPrefix = "person:"

    init?(pageID id: Note.ID?) {
        guard let id else { return nil }
        if id.hasPrefix(Self.tagPrefix), id.count > Self.tagPrefix.count {
            self = .tag(String(id.dropFirst(Self.tagPrefix.count)))
        } else if id.hasPrefix(Self.personPrefix), id.count > Self.personPrefix.count {
            self = .person(String(id.dropFirst(Self.personPrefix.count)))
        } else { return nil }
    }

    var name: String { switch self { case .tag(let name), .person(let name): name } }
    /// As its tab says it: a tag as it's written.
    var title: String { isTag ? "#" + name : name }
    var pageID: Note.ID { (isTag ? Self.tagPrefix : Self.personPrefix) + name }
    var isTag: Bool { if case .tag = self { true } else { false } }
    var kind: String { isTag ? "Tag" : "Person" }
}

/// A change to the tags' tree that needs another tag chosen.
enum TopicEdit: Identifiable, Equatable {
    /// Makes a tag part of another.
    case move(String)
    /// Puts a tag, new or not, in this one; or at the top level (nil).
    case add(to: String?)

    var id: String {
        switch self {
        case .move(let name): "move:" + name
        case .add(let name): "add:" + (name ?? "")
        }
    }

    var question: String {
        switch self {
        case .move(let name): "What is “\(name)” part of?"
        case .add(let name): name.map { "Nest a tag in “\($0)”" } ?? "Add a tag"
        }
    }
}

extension VaultStore {
    /// Whether the sidebar's Tags lists the vault's own arrangement of them (`TopicTree`), not
    /// only those nested with slashes.
    var arrangesTags: Bool { !topicTree.isEmpty }

    /// Whether any note has it, or it's in the tree.
    func isTopic(_ name: String) -> Bool {
        topicTree.contains(name) || topicCounts[name.lowercased()] != nil || tagTree.entries.contains { $0.id == name.lowercased() }
    }

    /// A tag as the tree spells it, or its notes do.
    func topicSpelling(_ name: String) -> String {
        topicTree.spelling(name) ?? topicNames[name.lowercased()] ?? tagTree.entries.first { $0.id == name.lowercased() }?.tag ?? name
    }

    /// The tags notes have, in their properties or their text, that have yet to be given a
    /// place, by name.
    var unplacedTopics: [String] {
        var found = topicNames
        for entry in tagTree.entries where entry.count > 0 && found[entry.id] == nil { found[entry.id] = entry.tag }
        return found.values.filter { !topicTree.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The folder whose place in the sidebar shows everyone the notes name: People, at the
    /// vault's top level.
    var peoplePlace: SidebarPlace? {
        guard !personNames.isEmpty else { return nil }
        return folderTree.noteCounts.keys.first { $0.lowercased() == "people" }.map { .folder($0) }
    }

    /// The person a note is the page of, if any: by its name or another it goes by.
    func subject(of note: Note) -> Subject? {
        if let page = unwrittenPage(of: note.id) { return Subject(pageID: page) }
        let names = [note.name] + (otherNames[note.name.lowercased()] ?? [])
        return names.first { personNames[$0.lowercased()] != nil && pageNote(of: .person($0))?.id == note.id }.map { .person(personNames[$0.lowercased()] ?? $0) }
    }

    /// What a page's ID opens: a person's note, if there is one by now.
    func opened(_ id: Note.ID) -> Note.ID { Subject(pageID: id).flatMap { pageNote(of: $0)?.id } ?? id }
}

extension VaultModel {
    func openTag(_ name: String) { selection = pageID(ofTag: name) }

    func pageID(ofTag name: String) -> Note.ID { Subject.tag(store.topicSpelling(name)).pageID }

    /// The tag whose page a tab shows.
    func shownTag(_ id: Note.ID?) -> String? { if case .tag(let tag)? = Subject(pageID: id) { tag } else { nil } }

    /// Whether a tab can show this: a note there is, or a tag's or person's page.
    func canShow(_ id: Note.ID) -> Bool { store.notesByID[id] != nil || Subject(pageID: id) != nil }

    /// The note a tab shows: one there is, or the one a person's page would be.
    func shownNote(_ id: Note.ID?) -> Note? { note(id) ?? store.pageNote(id) }

    /// Whether the list is of the vault's tags, as they're arranged.
    var listsArrangedTags: Bool { place == .tags && store.arrangesTags }

    /// The tags whose names are nearest what's typed, or another name they go by.
    func tags(_ all: [(tag: String, count: Int)], named typed: String, limit: Int) -> [(tag: String, count: Int)] {
        var found: [(tag: (tag: String, count: Int), rank: Int)] = []
        for tag in all {
            let names = [tag.tag] + store.topicTree.aliases(of: tag.tag)
            if let rank = names.compactMap({ FilterText.rank($0, typed: typed) }).min() {
                found.append((tag, rank))
            } else if Fuzzy.score(query: typed, name: tag.tag) != nil { found.append((tag, 5)) }
        }
        found.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.tag.count > $1.tag.count }
        return found.prefix(limit).map(\.tag)
    }

    /// All the tags, in the sidebar; without one, in the palette.
    func showTags() {
        if showsNoteList { browse(.tags) } else { browseInPalette(.tags) }
    }

    /// Every note about a tag, or anything nested in it, in the list.
    func listNotes(taggedWith name: String) {
        if !showsNoteList { toggleNoteList() }
        browse(.everything)
        filterTokens = [FilterText.term(property: TopicTree.property, is: name)]
    }

    /// Does what was asked with the tag chosen; nil for the top level. Says what it did, with
    /// an Undo: a tag can take hundreds of notes with it.
    func perform(_ edit: TopicEdit, with choice: String?) {
        let done: String = switch edit {
        case .move(let name): choice.map { "Moved “\(name)” into “\($0)”" } ?? "Moved “\(name)” to the top level"
        case .add(let parent): parent.map { "Nested “\(choice ?? "")” in “\($0)”" } ?? "Added “\(choice ?? "")”"
        }
        store.changeTopics("Couldn’t change the tags", done: done) { tree in
            switch edit {
            case .move(let name): tree.put(name, in: choice)
            case .add(let parent): if let choice { tree.put(choice, in: parent) }
            }
        }
    }

    /// What can be done with a tag: for its row in the list, and in its page's menu (`isOpen`).
    func tagMenuItems(_ name: String, isOpen: Bool = false) -> [NSMenuItem] {
        let id = pageID(ofTag: name), isPlaced = store.topicTree.contains(name)
        var items: [NSMenuItem] = isOpen ? [] : [
            BlockMenuItem("Open in New Tab") { self.newTab(noteID: id) },
            BlockMenuItem("Open to the Side") { self.openToTheSide(id) },
        ]
        items.append(BlockMenuItem("Show in Notes List") { self.listNotes(taggedWith: name) })
        items.append(.separator())
        if isOpen, isPlaced {
            items.append(BlockMenuItem(store.topicTree.description(of: name) == nil ? "Add Description" : "Edit Description") { self.describing = id })
        }
        items.append(BlockMenuItem("Move Tag…") { self.editingTopics = .move(name) })
        items.append(BlockMenuItem("Add Nested Tag…") { self.editingTopics = .add(to: name) })
        if isPlaced {
            items.append(BlockMenuItem("Take Out of List") {
                self.store.changeTopics("Couldn’t change the tags", done: "Took “\(name)” out of the list") { $0.remove(name) }
            })
        }
        items.append(BlockMenuItem("Rename Tag…") { self.renamingAcrossVault = .tag(name) })
        items.append(.separator())
        items.append(BlockMenuItem("Copy All Tags as Markdown") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.store.topicTree.markdown, forType: .string)
        })
        return items
    }

    /// A page with no note yet has nothing to rename: a person's name is in the notes that name them.
    func rename(unwritten note: Note, to title: String) { NSSound.beep() }
}

// MARK: On a note

extension VaultModel {
    /// Here, or as links open: ⌘ in a new tab, ⌥⌘ on the other side.
    func openFromPage(_ id: Note.ID, inPane paneID: NotePane.ID) {
        let keys = NSEvent.modifierFlags.intersection([.command, .option])
        open(id, inPane: paneID, as: keys == [.command, .option] ? .otherSide : keys == .command ? .newTab : .here)
    }
}

/// A note's `description`, under its title: a sentence or two, too long for its line of facts. Shown if
/// there is one, or it's being added from the note's menu (`VaultModel.describing`).
struct DescriptionField: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var model: VaultModel
    @State private var draft = ""
    @FocusState private var isWriting: Bool

    /// The property, as the note spells it: its description, or else its `tl;dr`.
    static func property(of frontmatter: Frontmatter?) -> Frontmatter.Property? { PropertyChips.description(in: frontmatter) }

    private var saved: String { Self.property(of: session.frontmatter)?.values.joined(separator: " ") ?? "" }

    var body: some View {
        TextField("Add a description", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: model.store.noteTypography.bodySize * model.textScale))
            .foregroundStyle(.secondary)
            .focused($isWriting)
            .onSubmit { isWriting = false }
            .onExitCommand { draft = saved; isWriting = false }
            .onAppear {
                draft = saved
                if model.describing == session.note.id { DispatchQueue.main.async { isWriting = true } }
            }
            // (Changed elsewhere, unless something else is being written here.)
            .onChange(of: saved) { old, new in if !isWriting || draft == old { draft = new } }
            .onChange(of: isWriting) { _, writing in
                guard !writing else { return }
                save()
                if model.describing == session.note.id { model.describing = nil }
            }
            .onDisappear(perform: save)
    }

    private func save() {
        let line = draft.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard line != saved else { return }
        let key = Self.property(of: session.frontmatter)?.key ?? PropertyChips.description
        if line.isEmpty { session.removeProperty(key) } else { session.setProperty(key, to: [line], isList: false) }
    }
}

/// Below a person's own text: the notes with them, by them and that mention them, in the table
/// lists have. Drawn, not written in the file.
struct SubjectNotesList: View {
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let note: Note
    let paneID: VaultModel.NotePane.ID
    /// How the tables are sorted, and their columns, while the page is open.
    @State private var list = ListDefinition(sort: [NoteQuery.Sort(.modified, descending: true)], columns: ["date edited", "type", "tags"])
    /// How many of each group's notes show, once more are asked for.
    @State private var rows: [String: Int] = [:]
    private static let folded = 10, step = 50
    /// Mostly the title's: the rest are short.
    private static let widths: [String: CGFloat] = [ListTable.titleID: 270, "date edited": 96, "type": 70, "tags": 110]

    var body: some View {
        if let subject = store.subject(of: note) {
            let content = store.notes(of: subject)
            VStack(alignment: .leading, spacing: 24) {
                if content.groups.isEmpty { Text("No notes yet").foregroundStyle(.secondary) }
                ForEach(content.groups) { group in table(of: group) }
            }
            .font(.callout)
            .padding(.leading, 5) // In line with the text, as the header is.
            .padding(.top, 28)
            .padding(.bottom, 40)
            .frame(maxWidth: store.textColumnWidth, alignment: .leading)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
    }

    private func table(of group: VaultStore.SubjectNotes.Group) -> some View {
        let ids = sorted(group.notes), limit = rows[group.id] ?? Self.folded
        let next = limit + Self.step
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(group.title)
                Text(ids.count.formatted()).foregroundStyle(.tertiary).monospacedDigit()
            }
            .foregroundStyle(.secondary)
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugMoreRows"))) { _ in rows[group.id] = next }
            #endif
            ListResults(list: list, listID: "people-pages", ids: ids, limit: limit,
                        moreLabel: ids.count <= next ? "Show all \(ids.count.formatted())" : "Show \(Self.step) more",
                        more: { rows[group.id] = next }, model: model, store: store, paneID: paneID,
                        write: { list = $0 },
                        less: limit > Self.folded ? ("Show fewer", { rows[group.id] = nil }) : nil,
                        wrapsRows: false, showsCount: false, firstWidths: Self.widths)
        }
    }

    /// In the order the table's sorted: by a fact of the notes here, or by a property as the
    /// index has it (as they were, until it answers).
    private func sorted(_ notes: [Note]) -> [Note.ID] {
        guard let sort = list.sort.first else { return notes.map(\.id) }
        func ordered<T: Comparable>(_ fact: (Note) -> T) -> [Note.ID] {
            notes.sorted { sort.descending ? fact($0) > fact($1) : fact($0) < fact($1) }.map(\.id)
        }
        switch sort.key {
        case .field(.modified): return ordered(\.modified)
        case .field(.created): return ordered(\.created)
        case .field(.folder): return ordered { FolderTree.folder(of: $0.id) }
        case .field(.title):
            return notes.sorted { $0.title.localizedStandardCompare($1.title) == (sort.descending ? .orderedDescending : .orderedAscending) }.map(\.id)
        case .property:
            let named = [TopicTree.property, "people", "author", "authors"].map { NoteQuery.Filter.property($0, .exists) }
            guard let all = store.noteIDs(matching: NoteQuery([.any(named)], sort: list.sort)) else { return notes.map(\.id) }
            let own = Set(notes.map(\.id)), found = all.filter(own.contains), seen = Set(found)
            return found + notes.map(\.id).filter { !seen.contains($0) }
        }
    }
}

/// Measures the list, so the editor can make room for it below the text.
struct SubjectNotesHost: View {
    let model: VaultModel
    let note: Note
    let paneID: VaultModel.NotePane.ID
    let onHeight: (CGFloat) -> Void

    var body: some View {
        SubjectNotesList(model: model, store: model.store, note: note, paneID: paneID)
            .environmentObject(model)
            .transaction { $0.animation = nil }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in DispatchQueue.main.async { onHeight(height) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: Choosing a tag

/// Finds a tag by name, for the tree: each with what it's part of. Where one can be added,
/// what's typed can be new.
struct TopicChooser: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let edit: TopicEdit
    let isPopover: Bool
    @State private var typed = ""
    /// -1 for none, so Return does nothing until something's typed or picked.
    @State private var highlighted = -1
    /// One in the tree already, chosen to nest here: whether to move it is asked, as all its
    /// notes go with it.
    @State private var settling: String?
    @FocusState private var isTyping: Bool

    private struct Choice: Identifiable {
        /// Nil for the top level.
        let topic: String?
        let label: String
        var place = ""
        var isNew = false
        var id: String { (isNew ? "new:" : "topic:") + (topic ?? "") }
    }

    private static var rowHeight: CGFloat { menuRow(26) }

    private var choices: [Choice] {
        let store = model.store, tree = store.topicTree, counts = store.topicCounts
        let name = TopicTree.cleaned(typed), low = name.lowercased()
        let fits: (String) -> Bool = switch edit {
        case .move(let topic): { tree.canPut(topic, in: $0) && tree.parent(of: topic) != $0 }
        case .add(let parent?): { tree.canPut($0, in: parent) && tree.parent(of: $0) != parent }
        case .add(nil): { !tree.contains($0) || tree.parent(of: $0) != nil }
        }
        // Tags to put something in: those in the tree. To add: any.
        let isAdding = if case .add = edit { true } else { false }
        // (Those in the tree already only once something's typed: choosing one moves it.)
        let all = (isAdding && low.isEmpty ? [] : tree.names) + (isAdding ? store.unplacedTopics : [])
        var found = all.filter { (low.isEmpty || $0.lowercased().contains(low)) && fits($0) }.map { ($0, counts[$0.lowercased()] ?? 0, $0.lowercased().hasPrefix(low)) }
        found.sort { a, b in a.2 != b.2 ? a.2 : a.1 != b.1 ? a.1 > b.1 : a.0 < b.0 }
        var choices = found.prefix(60).map { topic, _, _ in
            Choice(topic: topic, label: topic, place: tree.contains(topic) ? tree.path(to: topic).joined(separator: " › ") : "Not placed yet")
        }
        if case .move(let topic) = edit, low.isEmpty, !(tree.contains(topic) && tree.parent(of: topic) == nil) {
            choices.insert(Choice(topic: nil, label: "Nothing: top level"), at: 0)
        }
        if !low.isEmpty, !store.isTopic(name) {
            let new = name
            choices.append(Choice(topic: new, label: "New tag “\(new)”", isNew: true))
        }
        return choices
    }

    var body: some View {
        if let settling, case .add(let parent?) = edit { settle(settling, in: parent) } else { finder }
    }

    private func settle(_ topic: String, in parent: String) -> some View {
        let path = model.store.topicTree.path(to: topic), count = model.store.topicCounts[topic.lowercased()] ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            Text("“\(topic)” is already in the list").font(.headline)
            Text((path.isEmpty ? "It’s at the top level" : "It’s in " + path.joined(separator: " › ")) + ", with \(count == 1 ? "1 note" : "\(count.formatted()) notes").")
                .foregroundStyle(.secondary)
            HStack {
                Button("Back") { settling = nil }
                Spacer()
                Button("Move it here") { dismiss(); model.perform(.move(topic), with: parent) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(isPopover ? Corners.popoverInset(12) : 20)
        .frame(width: isPopover ? 320 : 400)
    }

    private var finder: some View {
        let choices = choices
        return VStack(alignment: .leading, spacing: 8) {
            Text(edit.question).font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(2)
            TextField("Find a tag", text: $typed)
                .focused($isTyping)
                .onAppear { DispatchQueue.main.async { isTyping = true } }
                .onChange(of: typed) { _, new in highlighted = new.isEmpty ? -1 : 0 }
                .onSubmit { if choices.indices.contains(highlighted) { pick(choices[highlighted]) } }
                .onKeyPress(.downArrow) { move(1, among: choices.count) }
                .onKeyPress(.upArrow) { move(-1, among: choices.count) }
                .modifier(FindField())
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                            TopicChoiceRow(label: choice.label, place: choice.place, symbol: choice.isNew ? "plus" : nil, isHighlighted: index == highlighted) { pick(choice) }
                                .frame(height: Self.rowHeight)
                                .lightsWhenPointedAt(index, $highlighted)
                        }
                    }
                }
                .frame(height: Self.rowHeight * 9)
                .onChange(of: highlighted) { _, index in if choices.indices.contains(index), !MenuPointer.isInUse { scroller.scrollTo(choices[index].id) } }
            }
            .overlay { if choices.isEmpty { Text(typed.isEmpty ? "Type a tag’s name" : "No tags").foregroundStyle(.secondary) } }
            if !isPopover {
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(isPopover ? Corners.popoverInset(12) : 20)
        .frame(width: isPopover ? 320 : 400)
    }

    private func pick(_ choice: Choice) {
        if case .add(_?) = edit, let topic = choice.topic, model.store.topicTree.contains(topic) { return settling = topic }
        dismiss()
        model.perform(edit, with: choice.topic)
    }

    private func move(_ step: Int, among count: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        highlighted = highlighted < 0 ? (step > 0 ? 0 : count - 1) : (highlighted + step + count) % count
        return .handled
    }
}

/// As the field in every other picker (today, the system's).
private struct FindField: ViewModifier {
    func body(content: Content) -> some View {
        if LightLook.now.isOneShape { content.modifier(PopoutField(finds: true)) } else { content.textFieldStyle(.roundedBorder) }
    }
}

/// A tag to choose, with where it is after its name, cut short first.
struct TopicChoiceRow: View {
    let label: String
    var place = ""
    var symbol: String?
    let isHighlighted: Bool
    let action: () -> Void

    var body: some View {
        let isLit = isHighlighted
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                Text(label).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                Text(place).font(.caption).lineLimit(1).truncationMode(.head)
                    .foregroundStyle(isLit ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            .foregroundStyle(isLit ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
            .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: menuCorner(5), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(place.isEmpty ? label : place + " › " + label)
    }
}

// MARK: Unfolding them all

/// Unfolds every tag in the list, or, with any open, folds them all. (Not while searching, when
/// they're a plain list.)
struct FoldTagsButton: View {
    @EnvironmentObject private var model: VaultModel
    /// What's unfolded in the sidebar (see `SidebarTable.expandedFolders`): the tags among it.
    @AppStorage("expandedSidebarFolders") private var expandedFolders = ""

    var body: some View {
        let tree = model.store.topicTree
        if !model.isFiltering, tree.unfolds {
            let isOpen = tree.isUnfolded(in: expandedFolders), label = isOpen ? "Fold all" : "Unfold all"
            BarIcon(symbol: isOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical", label: label, help: label) {
                expandedFolders = tree.unfolding(!isOpen, in: expandedFolders)
            }
        }
    }
}

/// The tags' part of what's unfolded in the sidebar, which is kept as lines of keys (see
/// `VaultModel.expansionKey(topic:above:)`), folders' among them.
extension TopicTree {
    private var top: [String] { children(of: nil) + stranded }

    /// Whether any tag has others in it.
    var unfolds: Bool { top.contains { !children(of: $0).isEmpty } }

    /// Whether any at the top level is unfolded.
    @MainActor func isUnfolded(in kept: String) -> Bool {
        let keys = Set(kept.split(separator: "\n").map(String.init))
        return top.contains { !children(of: $0).isEmpty && keys.contains(VaultModel.expansionKey(topic: $0, above: [])) }
    }

    /// What's kept, with every tag unfolded, or none.
    @MainActor func unfolding(_ open: Bool, in kept: String) -> String {
        var keys = Set(kept.split(separator: "\n").map(String.init).filter { !$0.hasPrefix(Subject.tagPrefix) })
        func add(_ name: String, _ above: [String]) {
            let inside = children(of: name)
            guard !above.contains(name), !inside.isEmpty else { return }
            keys.insert(VaultModel.expansionKey(topic: name, above: above))
            inside.forEach { add($0, above + [name]) }
        }
        if open { top.forEach { add($0, []) } }
        return keys.sorted().joined(separator: "\n")
    }
}
