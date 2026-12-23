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
    /// Makes a topic part of another, instead of this one where it's part of two.
    case move(String, from: String?)
    /// Makes it part of another as well.
    case alsoIn(String)
    /// Puts a topic, new or not, in this one; or at the top level (nil).
    case add(to: String?)

    var id: String {
        switch self {
        case .move(let name, let from): "move:\(name):\(from ?? "")"
        case .alsoIn(let name): "also:" + name
        case .add(let name): "add:" + (name ?? "")
        }
    }

    var question: String {
        switch self {
        case .move(let name, _): "What is “\(name)” part of?"
        case .alsoIn(let name): "What else is “\(name)” part of?"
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

    /// The topics notes are on that aren't in the tree, by name.
    var unplacedTopics: [String] {
        topicNames.values.filter { !topicTree.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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
        // (Of two notes with one name, the one links go to.)
        guard linkResolver.resolve(wikiTarget: note.name, from: "")?.id == note.id else { return nil }
        let names = [note.name] + (otherNames[note.name.lowercased()] ?? [])
        if let name = names.first(where: topicTree.contains) { return .topic(topicSpelling(name)) }
        if let name = names.first(where: { personNames[$0.lowercased()] != nil }) { return .person(personNames[name.lowercased()] ?? name) }
        return names.first { topicCounts[$0.lowercased()] != nil }.map { .topic(topicSpelling($0)) }
    }

    /// What a page's ID opens: the note, if there is one by now.
    func opened(_ id: Note.ID) -> Note.ID { Subject(pageID: id).flatMap { topicNote($0.name)?.id } ?? id }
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
        case .move(let name, _): choice.map { "Moved “\(name)” into “\($0)”" } ?? "Moved “\(name)” to the top level"
        case .alsoIn(let name): "“\(name)” is now part of “\(choice ?? "")” too"
        case .add(let parent): parent.map { "Nested “\(choice ?? "")” in “\($0)”" } ?? "Added “\(choice ?? "")”"
        }
        store.changeTopics("Couldn’t change the topic tree", done: done) { tree in
            switch edit {
            case .move(let name, let from): tree.put(name, in: choice, insteadOf: from)
            case .alsoIn(let name): if let choice { tree.add(name, to: choice) }
            case .add(let parent): if let choice { tree.put(choice, in: parent) }
            }
        }
    }

    /// What can be done with a topic: for its row in the tree, and in its note's menu (`isOpen`).
    /// `parent` is what it's shown under, where it's part of two.
    func topicMenuItems(_ name: String, under parent: String?, isOpen: Bool = false) -> [NSMenuItem] {
        let id = pageID(ofTopic: name), parents = store.topicTree.parents(of: name)
        var items: [NSMenuItem] = isOpen ? [] : [
            BlockMenuItem("Open in New Tab") { self.newTab(noteID: id) },
            BlockMenuItem("Open to the Side") { self.openToTheSide(id) },
        ]
        items.append(BlockMenuItem("Show in Notes List") { self.listNotes(onTopic: name) })
        items.append(.separator())
        items.append(BlockMenuItem("Move Topic…") { self.editingTopics = .move(name, from: parents.count > 1 ? parent : nil) })
        if !parents.isEmpty { items.append(BlockMenuItem("Also Part Of…") { self.editingTopics = .alsoIn(name) }) }
        items.append(BlockMenuItem("Add Nested Topic…") { self.editingTopics = .add(to: name) })
        if parents.count > 1, let parent {
            items.append(BlockMenuItem("Remove from “\(parent)”") {
                self.store.changeTopics("Couldn’t change the topic tree", done: "Took “\(name)” out of “\(parent)”") { $0.put(name, in: nil, insteadOf: parent) }
            })
        }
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
        if let note = store.topicNote(name), note.name.caseInsensitiveCompare(name) == .orderedSame { renaming = note } else {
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

/// Above a topic's title: its way down the tree, a line for each topic it's part of.
struct TopicCrumbs: View {
    @ObservedObject var model: VaultModel
    let topic: String
    let paneID: VaultModel.NotePane.ID
    /// The line whose chooser is open.
    @State private var choosing: TopicEdit?

    var body: some View {
        let tree = model.store.topicTree, parents = tree.parents(of: topic)
        VStack(alignment: .leading, spacing: 0) {
            if parents.isEmpty {
                line([], edit: .move(topic, from: nil), action: tree.contains(topic) ? "Move…" : "Choose what it’s part of…")
            }
            ForEach(parents, id: \.self) { parent in
                line(tree.path(to: parent) + [parent], edit: .move(topic, from: parents.count > 1 ? parent : nil), action: "Move…")
            }
        }
        .padding(.leading, -PanePath.padding)
    }

    private func line(_ path: [String], edit: TopicEdit, action: String) -> some View {
        PropertyFlow(spacing: 0) {
            TextButton(text: "Topics", help: "Show the topic tree") { model.showTopicTree() }
            ForEach(path, id: \.self) { name in
                HStack(spacing: 0) {
                    Text("/").foregroundStyle(.tertiary).padding(.horizontal, 1)
                    TextButton(text: name, help: "Open “\(name)”") { model.openFromPage(model.pageID(ofTopic: name), inPane: paneID) }
                }
            }
            TextButton(text: action, help: "Choose what “\(topic)” is part of", isAccented: true) { choosing = edit }
                .padding(.leading, 6)
                .popover(isPresented: $choosing.isShowing(edit), arrowEdge: .bottom) { TopicChooser(edit: edit, isPopover: true).environmentObject(model) }
        }
        .font(PanePath.font)
    }
}

/// Under a topic's properties: the topics nested in it.
struct NestedTopics: View {
    @ObservedObject var model: VaultModel
    let topic: String
    let paneID: VaultModel.NotePane.ID
    @State private var choosing: TopicEdit?

    var body: some View {
        let children = model.store.topicTree.children(of: topic), counts = model.store.topicCounts, edit = TopicEdit.add(to: topic)
        PropertyFlow(spacing: 6) {
            if !children.isEmpty {
                Text("Nested topics:").foregroundStyle(.secondary).padding(.trailing, 2)
                ForEach(children, id: \.self) { child in
                    TopicPill(name: child, count: counts[child.lowercased()] ?? 0) { model.openFromPage(model.pageID(ofTopic: child), inPane: paneID) }
                }
            }
            TextButton(text: "Add nested topic", help: "Nest a topic in “\(topic)”", isAccented: true) { choosing = edit }
                .padding(.leading, children.isEmpty ? -PanePath.padding : 0)
                .popover(isPresented: $choosing.isShowing(edit), arrowEdge: .bottom) { TopicChooser(edit: edit, isPopover: true).environmentObject(model) }
        }
        .font(.callout)
    }
}

private extension Binding where Value == TopicEdit? {
    func isShowing(_ edit: TopicEdit) -> Binding<Bool> {
        Binding<Bool> { wrappedValue == edit } set: { if !$0, wrappedValue == edit { wrappedValue = nil } }
    }
}

extension VaultModel {
    /// Here, or as links open: ⌘ in a new tab, ⌥⌘ on the other side.
    func openFromPage(_ id: Note.ID, inPane paneID: NotePane.ID) {
        let keys = NSEvent.modifierFlags.intersection([.command, .option])
        open(id, inPane: paneID, as: keys == [.command, .option] ? .otherSide : keys == .command ? .newTab : .here)
    }
}

/// A note's `description`, under its title: a sentence or two, too long for a chip. On a
/// topic's or person's note it's asked for; on any other it shows if there is one.
struct DescriptionField: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var model: VaultModel
    let prompt: String
    @State private var draft = ""
    @FocusState private var isWriting: Bool

    /// The property, as the note spells it.
    static func property(of frontmatter: Frontmatter?) -> Frontmatter.Property? {
        frontmatter?.properties.first { $0.key.lowercased() == PropertyChips.description }
    }

    private var saved: String { Self.property(of: session.frontmatter)?.values.joined(separator: " ") ?? "" }

    var body: some View {
        TextField(prompt, text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: model.store.typography.bodySize * model.textScale))
            .foregroundStyle(.secondary)
            .focused($isWriting)
            .onSubmit { isWriting = false }
            .onExitCommand { draft = saved; isWriting = false }
            .onAppear { draft = saved }
            .onChange(of: saved) { _, new in if !isWriting { draft = new } }
            .onChange(of: isWriting) { _, writing in if !writing { save() } }
            .onDisappear(perform: save)
    }

    private func save() {
        let line = draft.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard line != saved else { return }
        let key = Self.property(of: session.frontmatter)?.key ?? PropertyChips.description
        if line.isEmpty { session.removeProperty(key) } else { session.setProperty(key, to: [line], isList: false) }
    }
}

/// Below a topic's or person's own text: the notes on it, those on a nested topic under that
/// topic's name; or those with them, by them and about them. Drawn, not written in the file.
struct SubjectNotesList: View {
    @ObservedObject var model: VaultModel
    @ObservedObject var store: VaultStore
    let note: Note
    let paneID: VaultModel.NotePane.ID
    /// The groups whose notes all show, not only the latest.
    @State private var whole: Set<String> = []

    /// How many of each group's notes show at first: fewer under each nested topic, as there
    /// can be twenty of those, and every row is drawn as the note opens.
    private static func latest(of group: VaultStore.SubjectNotes.Group) -> Int { group.topic == nil ? 8 : 3 }

    var body: some View {
        if let subject = store.subject(of: note) {
            let content = store.notes(of: subject)
            VStack(alignment: .leading, spacing: 0) {
                Divider().padding(.trailing, 5)
                HStack {
                    Text(content.count == 1 ? "1 note" : "\(content.count.formatted()) notes").foregroundStyle(.secondary)
                    Spacer()
                    if subject.isTopic, content.count > 0 {
                        Button("Show in notes list") { model.listNotes(onTopic: subject.name) }
                            .buttonStyle(.link)
                            .help("List every note on \(subject.name), to filter further")
                    }
                }
                .font(.callout)
                .padding(.top, 14)
                ForEach(content.groups) { group in notes(of: group) }
            }
            .padding(.leading, 5) // In line with the text, as the header is.
            .padding(.top, 20)
            .padding(.bottom, 40)
            .frame(maxWidth: store.textColumnWidth, alignment: .leading)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func notes(of group: VaultStore.SubjectNotes.Group) -> some View {
        let shown = whole.contains(group.id) ? group.notes : Array(group.notes.prefix(Self.latest(of: group)))
        HStack(spacing: 0) {
            if let topic = group.topic {
                TextButton(text: topic, help: "Open “\(topic)”") { model.openFromPage(model.pageID(ofTopic: topic), inPane: paneID) }
            } else {
                Text(group.title).padding(.horizontal, PanePath.padding)
            }
            Text(group.notes.count.formatted()).foregroundStyle(.tertiary).monospacedDigit()
        }
        .frame(height: 22)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.leading, -PanePath.padding)
        .padding(.top, 18)
        .padding(.bottom, 2)
        ForEach(shown) { note in
            TopicNoteRow(note: note, topics: store.topicsByNote[note.id] ?? [], sort: model.sort) { model.openFromPage(note.id, inPane: paneID) }
        }
        if group.notes.count > Self.latest(of: group) {
            Button(shown.count < group.notes.count ? "Show all \(group.notes.count.formatted())" : "Show fewer") {
                if whole.remove(group.id) == nil { whole.insert(group.id) }
            }
            .buttonStyle(.link)
            .font(.callout)
            .padding(.top, 6)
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

private struct TopicNoteRow: View {
    let note: Note
    let topics: [String]
    let sort: NoteSort
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let date = sort == .created ? note.created : note.modified
        let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        let day = date.formatted(isThisYear ? .dateTime.day().month() : .dateTime.day().month().year())
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title).lineLimit(1)
                Text(([day] + topics.prefix(4)).joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(Color.primary.opacity(isHovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -8)
        .onHover { isHovering = $0 }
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
        case .move(let topic, let from):
            { let parents = tree.parents(of: topic); return tree.canPut(topic, in: $0) && !(parents.contains($0) && $0 != from) && !(parents == [$0]) }
        case .alsoIn(let topic): { tree.canPut(topic, in: $0) && !tree.parents(of: topic).contains($0) }
        case .add(let parent?): { tree.canPut($0, in: parent) && !tree.parents(of: $0).contains(parent) }
        case .add(nil): { !tree.contains($0) || !tree.parents(of: $0).isEmpty }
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
        if case .move(let topic, _) = edit, low.isEmpty, !(tree.contains(topic) && tree.parents(of: topic).isEmpty) {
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
                if !path.isEmpty {
                    Button("Keep in both") { dismiss(); model.perform(.alsoIn(topic), with: parent) }
                }
                Button("Move it here") { dismiss(); model.perform(.move(topic, from: nil), with: parent) }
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
