import AppKit
import IndexKit
import SwiftUI
import VaultKit

/// What a note can be the page of: a topic, or a person. The page is their note, with where the
/// topic is above its text, and the notes on it (or with them) below. One with no note has a
/// page too, open in a tab by an ID of its own (`topic:Service design`), until there's
/// something to save in it (see `VaultStore.pageNote`).
enum Subject: Equatable {
    case topic(String), person(String)

    static let topicPrefix = "topic:", personPrefix = "person:"

    init?(pageID id: Note.ID?) {
        guard let id else { return nil }
        if id.hasPrefix(Self.topicPrefix), id.count > Self.topicPrefix.count {
            self = .topic(String(id.dropFirst(Self.topicPrefix.count)))
        } else if id.hasPrefix(Self.personPrefix), id.count > Self.personPrefix.count {
            self = .person(String(id.dropFirst(Self.personPrefix.count)))
        } else { return nil }
    }

    var name: String { switch self { case .topic(let name), .person(let name): name } }
    var pageID: Note.ID { (isTopic ? Self.topicPrefix : Self.personPrefix) + name }
    var isTopic: Bool { if case .topic = self { true } else { false } }
    /// The type its note has.
    var kind: String { isTopic ? "Topic" : "Person" }
}

/// A change to the topic tree that needs another topic chosen.
enum TopicEdit: Identifiable, Equatable {
    /// Makes a topic part of another.
    case move(String)
    /// Puts a topic, new or not, in this one; or at the top level (nil).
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
        case .add(let name): name.map { "Nest a topic in “\($0)”" } ?? "Add a topic"
        }
    }
}

extension VaultStore {
    /// The folder whose place in the sidebar shows the topic tree: Topics, at the vault's top level.
    var topicsPlace: SidebarPlace? {
        guard !topicTree.isEmpty else { return nil }
        return folderTree.noteCounts.keys.first { $0.lowercased() == "topics" }.map { .folder($0) }
    }

    /// Whether any note is on it, or it's in the tree.
    func isTopic(_ name: String) -> Bool { topicTree.contains(name) || topicCounts[name.lowercased()] != nil }

    /// A topic as the tree spells it, or its notes do.
    func topicSpelling(_ name: String) -> String {
        topicTree.spelling(name) ?? topicNames[name.lowercased()] ?? name
    }

    /// The topics notes are on that aren't in the tree, by name, but for people.
    var unplacedTopics: [String] {
        topicNames.values.filter { !topicTree.contains($0) && personNames[$0.lowercased()] == nil }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The folder whose place in the sidebar shows everyone the notes name: People, likewise.
    var peoplePlace: SidebarPlace? {
        guard !personNames.isEmpty else { return nil }
        return folderTree.noteCounts.keys.first { $0.lowercased() == "people" }.map { .folder($0) }
    }

    /// What a note is the page of, if anything: a topic by its name or another it goes by, if
    /// that's in the tree or notes are on it; else a person the notes name.
    func subject(of note: Note) -> Subject? {
        if let page = unwrittenPage(of: note.id) { return Subject(pageID: page) }
        let names = [note.name] + (otherNames[note.name.lowercased()] ?? [])
        func isPage(_ subject: Subject) -> Bool { pageNote(of: subject)?.id == note.id }
        if let name = names.first(where: { topicTree.contains($0) && isPage(.topic($0)) }) { return .topic(topicSpelling(name)) }
        if let name = names.first(where: { personNames[$0.lowercased()] != nil && isPage(.person($0)) }) { return .person(personNames[name.lowercased()] ?? name) }
        return names.first { topicCounts[$0.lowercased()] != nil && isPage(.topic($0)) }.map { .topic(topicSpelling($0)) }
    }

    /// What a page's ID opens: the note, if there is one by now.
    func opened(_ id: Note.ID) -> Note.ID { Subject(pageID: id).flatMap { pageNote(of: $0)?.id } ?? id }
}

extension VaultModel {
    func openTopic(_ name: String) { selection = pageID(ofTopic: name) }

    /// What to open for a topic: its note, or the page of one that has none.
    func pageID(ofTopic name: String) -> Note.ID { store.opened(Subject.topic(store.topicSpelling(name)).pageID) }

    /// Whether a tab can show this: a note there is, or a topic's or person's page.
    func canShow(_ id: Note.ID) -> Bool { store.notesByID[id] != nil || Subject(pageID: id) != nil }

    /// The note a tab shows: one there is, or the one a topic's or person's page would be.
    func shownNote(_ id: Note.ID?) -> Note? { note(id) ?? store.pageNote(id) }

    /// The whole tree, in the sidebar.
    func showTopicTree() {
        guard let place = store.topicsPlace, case .folder(let path) = place else { return NSSound.beep() }
        reveal(folder: path)
    }

    /// Every note on a topic, or anything nested in it, in the list.
    func listNotes(onTopic name: String) {
        if !showsNoteList { toggleNoteList() }
        browse(.everything)
        filterTokens = [FilterText.term(property: TopicTree.property, is: name)]
    }

    /// Does what was asked with the topic chosen; nil for the top level. Says what it did, with
    /// an Undo: a topic can take hundreds of notes with it.
    func perform(_ edit: TopicEdit, with choice: String?) {
        let done: String = switch edit {
        case .move(let name): choice.map { "Moved “\(name)” into “\($0)”" } ?? "Moved “\(name)” to the top level"
        case .add(let parent): parent.map { "Nested “\(choice ?? "")” in “\($0)”" } ?? "Added “\(choice ?? "")”"
        }
        store.changeTopics("Couldn’t change the topic tree", done: done) { tree in
            switch edit {
            case .move(let name): tree.put(name, in: choice)
            case .add(let parent): if let choice { tree.put(choice, in: parent) }
            }
        }
    }

    /// What can be done with a topic: for its row in the tree, and in its note's menu (`isOpen`).
    func topicMenuItems(_ name: String, isOpen: Bool = false) -> [NSMenuItem] {
        let id = pageID(ofTopic: name)
        var items: [NSMenuItem] = isOpen ? [] : [
            BlockMenuItem("Open in New Tab") { self.newTab(noteID: id) },
            BlockMenuItem("Open to the Side") { self.openToTheSide(id) },
        ]
        items.append(BlockMenuItem("Show in Notes List") { self.listNotes(onTopic: name) })
        items.append(.separator())
        items.append(BlockMenuItem("Move Topic…") { self.editingTopics = .move(name) })
        items.append(BlockMenuItem("Add Nested Topic…") { self.editingTopics = .add(to: name) })
        if store.topicTree.contains(name) {
            items.append(BlockMenuItem("Take Out of Tree") {
                self.store.changeTopics("Couldn’t change the topic tree", done: "Took “\(name)” out of the tree") { $0.remove(name) }
            })
        }
        items.append(BlockMenuItem("Rename Topic…") { self.rename(topic: name) })
        items.append(.separator())
        items.append(BlockMenuItem("Copy Topic Tree as Markdown") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.store.topicTree.markdown, forType: .string)
        })
        return items
    }

    /// Its note, if that has the topic's name, which links and the tree follow; else in every
    /// note on it.
    private func rename(topic name: String) {
        if let note = store.pageNote(of: .topic(name)), note.name.caseInsensitiveCompare(name) == .orderedSame { renaming = note } else {
            renamingAcrossVault = .value(property: TopicTree.property, value: store.writtenTopic(name))
        }
    }

    /// A new title for a page with no note yet: the topic's name in every note on it.
    func rename(unwritten note: Note, to title: String) {
        guard let page = store.unwrittenPage(of: note.id), case .topic(let name)? = Subject(pageID: page) else { return NSSound.beep() }
        store.rename(.value(property: TopicTree.property, value: store.writtenTopic(name)), to: "[[\(title)]]")
    }
}

// MARK: On its note

/// Above a topic's title: its way down the tree. What it's part of is changed in the note's
/// menu, or by dragging it in the tree.
struct TopicCrumbs: View {
    @ObservedObject var model: VaultModel
    let topic: String
    let paneID: VaultModel.NotePane.ID

    var body: some View {
        PropertyFlow(spacing: 0) {
            TextButton(text: "Topics", help: "Show the topic tree") { model.showTopicTree() }
            ForEach(model.store.topicTree.path(to: topic), id: \.self) { name in
                HStack(spacing: 0) {
                    Text("/").foregroundStyle(.tertiary).padding(.horizontal, 1)
                    TextButton(text: name, help: "Open “\(name)”") { model.openFromPage(model.pageID(ofTopic: name), inPane: paneID) }
                }
            }
        }
        .font(PanePath.font)
        .padding(.leading, -PanePath.padding)
    }
}

extension VaultModel {
    /// Here, or as links open: ⌘ in a new tab, ⌥⌘ on the other side.
    func openFromPage(_ id: Note.ID, inPane paneID: NotePane.ID) {
        let keys = NSEvent.modifierFlags.intersection([.command, .option])
        open(id, inPane: paneID, as: keys == [.command, .option] ? .otherSide : keys == .command ? .newTab : .here)
    }
}

/// A note's `description`, under its title: a sentence or two, too long for a chip. Shown if
/// there is one, or it's being added from the note's menu (`VaultModel.describing`).
struct DescriptionField: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var model: VaultModel
    @State private var draft = ""
    @FocusState private var isWriting: Bool

    /// The property, as the note spells it.
    static func property(of frontmatter: Frontmatter?) -> Frontmatter.Property? {
        frontmatter?.properties.first { $0.key.lowercased() == PropertyChips.description }
    }

    private var saved: String { Self.property(of: session.frontmatter)?.values.joined(separator: " ") ?? "" }

    var body: some View {
        TextField("Add a description", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: model.store.typography.bodySize * model.textScale))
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

/// Below a topic's or person's own text: the topics nested in it, and the notes on it (or with
/// them, by them and about them) in the table lists have. Drawn, not written in the file.
struct SubjectNotesList: View {
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let note: Note
    let paneID: VaultModel.NotePane.ID
    /// How the tables are sorted, and their columns, while the page is open.
    @State private var list = ListDefinition(sort: [NoteQuery.Sort(.modified, descending: true)], columns: ["date edited", "type", "topics"])
    /// How many of each group's notes show, once more are asked for.
    @State private var rows: [String: Int] = [:]
    private static let folded = 10, step = 50
    /// Mostly the title's: the rest are short.
    private static let widths: [String: CGFloat] = [ListTable.titleID: 270, "date edited": 96, "type": 70, "topics": 110]

    var body: some View {
        if let subject = store.subject(of: note) {
            let content = store.notes(of: subject)
            VStack(alignment: .leading, spacing: 24) {
                if case .topic(let topic) = subject { nested(in: topic) }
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

    @ViewBuilder private func nested(in topic: String) -> some View {
        let children = store.topicTree.children(of: topic), counts = store.topicCounts
        if !children.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nested topics").foregroundStyle(.secondary)
                PropertyFlow(spacing: 6) {
                    ForEach(children, id: \.self) { child in
                        TopicPill(name: child, count: counts[child.lowercased()] ?? 0) { model.openFromPage(model.pageID(ofTopic: child), inPane: paneID) }
                    }
                }
            }
        }
    }

    private func table(of group: VaultStore.SubjectNotes.Group) -> some View {
        let ids = sorted(group.notes), limit = rows[group.id] ?? Self.folded
        let next = limit + Self.step
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if group.title.isEmpty {
                    Text(ids.count == 1 ? "1 note" : "\(ids.count.formatted()) notes")
                } else {
                    Text(group.title)
                    Text(ids.count.formatted()).foregroundStyle(.tertiary).monospacedDigit()
                }
            }
            .foregroundStyle(.secondary)
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugMoreRows"))) { _ in rows[group.id] = next }
            #endif
            ListResults(list: list, listID: "topic-pages", ids: ids, limit: limit,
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

/// Words to click, shaded on hover, as a folder's in a note's path.
private struct TextButton: View {
    let text: String
    let help: String
    var isAccented = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .lineLimit(1)
                .foregroundStyle(isAccented ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .padding(.horizontal, PanePath.padding)
                .frame(height: 22)
                .background(Color.primary.opacity(isHovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
    }
}

private struct TopicPill: View {
    let name: String
    let count: Int
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(name).lineLimit(1)
                Text(count.formatted()).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Color.primary.opacity(isHovering ? 0.12 : 0.06), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Open “\(name)”")
    }
}

// MARK: Choosing a topic

/// Finds a topic by name, for the tree: each with what it's part of. Where one can be added,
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

    private static let rowHeight: CGFloat = 26

    private var choices: [Choice] {
        let store = model.store, tree = store.topicTree, counts = store.topicCounts
        let name = TopicTree.cleaned(typed), low = name.lowercased()
        let fits: (String) -> Bool = switch edit {
        case .move(let topic): { tree.canPut(topic, in: $0) && tree.parent(of: topic) != $0 }
        case .add(let parent?): { tree.canPut($0, in: parent) && tree.parent(of: $0) != parent }
        case .add(nil): { !tree.contains($0) || tree.parent(of: $0) != nil }
        }
        // Topics to put something in: those in the tree. To add: any.
        let isAdding = if case .add = edit { true } else { false }
        // (Those in the tree already only once something's typed: choosing one moves it.)
        let all = (isAdding && low.isEmpty ? [] : tree.names) + (isAdding ? store.unplacedTopics : [])
        var found = all.filter { (low.isEmpty || $0.lowercased().contains(low)) && fits($0) }.map { ($0, counts[$0.lowercased()] ?? 0, $0.lowercased().hasPrefix(low)) }
        found.sort { a, b in a.2 != b.2 ? a.2 : a.1 != b.1 ? a.1 > b.1 : a.0 < b.0 }
        var choices = found.prefix(60).map { topic, _, _ in
            Choice(topic: topic, label: topic, place: tree.contains(topic) ? tree.path(to: topic).joined(separator: " › ") : "Not in the tree")
        }
        if case .move(let topic) = edit, low.isEmpty, !(tree.contains(topic) && tree.parent(of: topic) == nil) {
            choices.insert(Choice(topic: nil, label: "Nothing: top level"), at: 0)
        }
        if !low.isEmpty, !store.isTopic(name) {
            let new = name.prefix(1).uppercased() + name.dropFirst()
            choices.append(Choice(topic: new, label: "New topic “\(new)”", isNew: true))
        }
        return choices
    }

    var body: some View {
        if let settling, case .add(let parent?) = edit { settle(settling, in: parent) } else { finder }
    }

    private func settle(_ topic: String, in parent: String) -> some View {
        let path = model.store.topicTree.path(to: topic), count = model.store.topicCounts[topic.lowercased()] ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            Text("“\(topic)” is already in the tree").font(.headline)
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
        .padding(isPopover ? 12 : 20)
        .frame(width: isPopover ? 320 : 400)
    }

    private var finder: some View {
        let choices = choices
        return VStack(alignment: .leading, spacing: 8) {
            Text(edit.question).font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(2)
            TextField("Find a topic", text: $typed)
                .textFieldStyle(.roundedBorder)
                .focused($isTyping)
                .onAppear { DispatchQueue.main.async { isTyping = true } }
                .onChange(of: typed) { _, new in highlighted = new.isEmpty ? -1 : 0 }
                .onSubmit { if choices.indices.contains(highlighted) { pick(choices[highlighted]) } }
                .onKeyPress(.downArrow) { move(1, among: choices.count) }
                .onKeyPress(.upArrow) { move(-1, among: choices.count) }
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                            TopicChoiceRow(label: choice.label, place: choice.place, symbol: choice.isNew ? "plus" : nil, isHighlighted: index == highlighted) { pick(choice) }
                                .frame(height: Self.rowHeight)
                        }
                    }
                }
                .frame(height: Self.rowHeight * 9)
                .onChange(of: highlighted) { _, index in if choices.indices.contains(index) { scroller.scrollTo(choices[index].id) } }
            }
            .overlay { if choices.isEmpty { Text(typed.isEmpty ? "Type a topic’s name" : "No topics").foregroundStyle(.secondary) } }
            if !isPopover {
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(isPopover ? 12 : 20)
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

/// A topic to choose, with where it is after its name, cut short first.
struct TopicChoiceRow: View {
    let label: String
    var place = ""
    var symbol: String?
    let isHighlighted: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let isLit = isHovering || isHighlighted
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
            .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(place.isEmpty ? label : place + " › " + label)
    }
}
