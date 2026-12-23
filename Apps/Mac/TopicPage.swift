import AppKit
import IndexKit
import SwiftUI
import VaultKit

/// A topic's page is open in a tab as a note is, by an ID of its own (`topic:Service design`),
/// whether or not the topic has a note.
enum TopicPageID {
    static let prefix = "topic:"
    static func id(of topic: String) -> Note.ID { prefix + topic }
    static func topic(of id: Note.ID?) -> String? {
        guard let id, id.hasPrefix(prefix), id.count > prefix.count else { return nil }
        return String(id.dropFirst(prefix.count))
    }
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
        case .add(let name): name.map { "Add a topic to “\($0)”" } ?? "Add a topic"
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

    /// The topic's own note, if it has one.
    func topicNote(_ name: String) -> Note? { linkResolver.resolve(wikiTarget: name, from: "") }
}

extension VaultModel {
    func openTopic(_ name: String) { selection = TopicPageID.id(of: store.topicSpelling(name)) }

    /// Whether a tab can show this: a note there is, or a topic's page.
    func canShow(_ id: Note.ID) -> Bool { store.notesByID[id] != nil || TopicPageID.topic(of: id) != nil }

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

    /// Does what was asked with the topic chosen; nil for the top level.
    func perform(_ edit: TopicEdit, with choice: String?) {
        store.changeTopics("Couldn’t change the topic tree") { tree in
            switch edit {
            case .move(let name, let from): tree.put(name, in: choice, insteadOf: from)
            case .alsoIn(let name): if let choice { tree.add(name, to: choice) }
            case .add(let parent): if let choice { tree.put(choice, in: parent) }
            }
        }
    }

    /// What can be done with a topic: for its row in the tree, and its page. `parent` is what
    /// it's shown under, where it's part of two.
    func topicMenuItems(_ name: String, under parent: String?) -> [NSMenuItem] {
        let id = TopicPageID.id(of: name), parents = store.topicTree.parents(of: name)
        var items: [NSMenuItem] = [
            BlockMenuItem("Open in New Tab") { self.newTab(noteID: id) },
            BlockMenuItem("Open to the Side") { self.openToTheSide(id) },
            BlockMenuItem("List Its Notes") { self.listNotes(onTopic: name) },
            .separator(),
            BlockMenuItem("Move…") { self.editingTopics = .move(name, from: parents.count > 1 ? parent : nil) },
        ]
        if !parents.isEmpty { items.append(BlockMenuItem("Also Part Of…") { self.editingTopics = .alsoIn(name) }) }
        items.append(BlockMenuItem("Add Topic…") { self.editingTopics = .add(to: name) })
        if parents.count > 1, let parent {
            items.append(BlockMenuItem("Remove from “\(parent)”") {
                self.store.changeTopics("Couldn’t change the topic tree") { $0.put(name, in: nil, insteadOf: parent) }
            })
        }
        items.append(.separator())
        items.append(BlockMenuItem("Rename…") {
            if let note = self.store.topicNote(name) { self.renaming = note } else {
                self.renamingAcrossVault = .value(property: TopicTree.property, value: self.store.writtenTopic(name))
            }
        })
        if store.topicTree.contains(name) {
            items.append(BlockMenuItem("Take Out of Tree") { self.store.changeTopics("Couldn’t change the topic tree") { $0.remove(name) } })
        }
        items.append(.separator())
        items.append(BlockMenuItem("Copy Topic Tree as Markdown") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.store.topicTree.markdown, forType: .string)
        })
        return items
    }
}

// MARK: The page

/// A topic's page: where it is in the tree, what it's about, the topics nested in it and its
/// notes, those on a nested topic under that topic's name. The page and the tree in the
/// sidebar are two views of one file: either can change it.
struct TopicPage: View {
    @EnvironmentObject private var model: VaultModel
    let topic: String
    let paneID: VaultModel.NotePane.ID
    @State private var about = ""
    @FocusState private var isWritingAbout: Bool
    /// The part of the page whose chooser is open.
    @State private var choosing: TopicEdit?
    /// The groups whose notes all show, not only the latest.
    @State private var whole: Set<String> = []

    private static let latest = 8
    private var tree: TopicTree { model.store.topicTree }
    private var isPlaced: Bool { tree.contains(topic) }

    var body: some View {
        let content = model.store.topicContent(topic)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    crumbs
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(topic)
                            .font(.system(size: 24 * model.store.typography.bodySize / 15 * model.textScale, weight: .semibold))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        BarMenu("Topic options", systemImage: "ellipsis", help: "Move, rename and more") {
                            let menu = NSMenu()
                            model.topicMenuItems(topic, under: tree.parents(of: topic).first).forEach(menu.addItem)
                            return menu
                        }
                    }
                }
                if isPlaced { aboutField.padding(.top, 2) }
                nested.padding(.top, 14)
                if let note = content.note { noteRow(note).padding(.top, 18) }
                HStack {
                    Text(content.count == 1 ? "1 note" : "\(content.count.formatted()) notes").foregroundStyle(.secondary)
                    Spacer()
                    if content.count > 0 {
                        Button("Show in list") { model.listNotes(onTopic: topic) }
                            .buttonStyle(.link)
                            .help("List every note on \(topic), to filter further")
                    }
                }
                .font(.callout)
                .padding(.top, 22)
                ForEach(content.groups) { group in notes(of: group) }
            }
            .padding(.top, 10)
            .padding(.bottom, 60)
            .frame(maxWidth: model.store.textColumnWidth, alignment: .leading)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
        .onAppear { about = tree.about(topic) ?? "" }
        .onChange(of: tree.about(topic)) { _, new in if !isWritingAbout { about = new ?? "" } }
        .onChange(of: isWritingAbout) { _, writing in if !writing { saveAbout() } }
        .onDisappear(perform: saveAbout)
    }

    private func saveAbout() {
        guard isPlaced, about.trimmingCharacters(in: .whitespacesAndNewlines) != tree.about(topic) ?? "" else { return }
        model.store.changeTopics("Couldn’t save what the topic is about") { $0.setAbout(about, of: topic) }
    }

    // MARK: Where it is

    /// Its way down the tree, a line for each topic it's part of.
    private var crumbs: some View {
        let parents = tree.parents(of: topic)
        return VStack(alignment: .leading, spacing: 0) {
            if parents.isEmpty {
                crumbLine([], edit: .move(topic, from: nil), action: isPlaced ? "Move…" : "Choose what it’s part of…")
            }
            ForEach(parents, id: \.self) { parent in
                crumbLine(tree.path(to: parent) + [parent], edit: .move(topic, from: parents.count > 1 ? parent : nil), action: "Move…")
            }
        }
        .padding(.leading, -PanePath.padding)
    }

    private func crumbLine(_ path: [String], edit: TopicEdit, action: String) -> some View {
        PropertyFlow(spacing: 0) {
            TextButton(text: "Topics", help: "Show the topic tree") { model.showTopicTree() }
            ForEach(path, id: \.self) { name in
                HStack(spacing: 0) {
                    Text("/").foregroundStyle(.tertiary).padding(.horizontal, 1)
                    TextButton(text: name, help: "Open “\(name)”") { openTopic(name) }
                }
            }
            TextButton(text: action, help: "Choose what “\(topic)” is part of", isAccented: true) { choosing = edit }
                .padding(.leading, 6)
                .popover(isPresented: isChoosing(edit), arrowEdge: .bottom) { TopicChooser(edit: edit, isPopover: true) }
        }
        .font(PanePath.font)
    }

    private func isChoosing(_ edit: TopicEdit) -> Binding<Bool> {
        Binding { choosing == edit } set: { if !$0, choosing == edit { choosing = nil } }
    }

    private func openTopic(_ topic: String) { open(TopicPageID.id(of: model.store.topicSpelling(topic))) }

    /// Here, or as links open: ⌘ in a new tab, ⌥⌘ on the other side.
    private func open(_ id: Note.ID) {
        let keys = NSEvent.modifierFlags.intersection([.command, .option])
        model.open(id, inPane: paneID, as: keys == [.command, .option] ? .otherSide : keys == .command ? .newTab : .here)
    }

    // MARK: What it's about, and what's in it

    private var aboutField: some View {
        TextField("Say what this is about…", text: $about, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: model.store.typography.bodySize * model.textScale))
            .foregroundStyle(.secondary)
            .focused($isWritingAbout)
            .onSubmit { isWritingAbout = false }
    }

    @ViewBuilder private var nested: some View {
        let children = tree.children(of: topic), counts = model.store.topicCounts, edit = TopicEdit.add(to: topic)
        PropertyFlow(spacing: 6) {
            if !children.isEmpty {
                Text("Nested topics:").foregroundStyle(.secondary).padding(.trailing, 2)
                ForEach(children, id: \.self) { child in
                    TopicPill(name: child, count: counts[child.lowercased()] ?? 0) { openTopic(child) }
                }
            }
            TextButton(text: "Add topic", help: "Add a topic to “\(topic)”", isAccented: true) { choosing = edit }
                .padding(.leading, children.isEmpty ? -PanePath.padding : 0)
                .popover(isPresented: isChoosing(edit), arrowEdge: .bottom) { TopicChooser(edit: edit, isPopover: true) }
        }
        .font(.callout)
    }

    // MARK: Its notes

    private func noteRow(_ note: Note) -> some View {
        Button { open(note.id) } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").foregroundStyle(Color.accentColor)
                Text("Your note on \(topic)").lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open “\(note.title)”")
    }

    @ViewBuilder private func notes(of group: VaultStore.TopicContent.Group) -> some View {
        let shown = whole.contains(group.id) ? group.notes : Array(group.notes.prefix(Self.latest))
        HStack(spacing: 0) {
            if group.topic == topic {
                Text("On \(topic)").padding(.horizontal, PanePath.padding)
            } else {
                TextButton(text: group.topic, help: "Open “\(group.topic)”") { openTopic(group.topic) }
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
            TopicNoteRow(note: note, topics: model.store.topicsByNote[note.id] ?? [], sort: model.sort) { open(note.id) }
        }
        if group.notes.count > Self.latest {
            Button(shown.count < group.notes.count ? "Show all \(group.notes.count.formatted())" : "Show fewer") {
                if whole.remove(group.id) == nil { whole.insert(group.id) }
            }
            .buttonStyle(.link)
            .font(.callout)
            .padding(.top, 6)
        }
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

/// On a topic's own note: its page, where its notes and its place in the tree are.
struct TopicReadout: View {
    @ObservedObject var model: VaultModel
    let note: Note
    let paneID: VaultModel.NotePane.ID

    var body: some View {
        let store = model.store
        if let topic = [note.title, note.name].first(where: store.isTopic), store.topicNote(topic)?.id == note.id {
            let count = store.topicCounts[topic.lowercased()] ?? 0, parent = store.topicTree.parents(of: topic).first
            Button { model.open(TopicPageID.id(of: store.topicSpelling(topic)), inPane: paneID, as: .here) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "lightbulb").frame(width: PropertiesStrip.chevronWidth)
                    Text((parent.map { "Topic in \($0)" } ?? "Topic") + " · " + (count == 1 ? "1 note" : "\(count.formatted()) notes")).lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open the topic’s page")
            .modifier(RelatedReadout.Standalone(isOn: true, columnWidth: store.textColumnWidth))
        }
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
        let all = tree.names + (isAdding ? store.unplacedTopics : [])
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
        let choices = choices
        VStack(alignment: .leading, spacing: 8) {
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
            .overlay { if choices.isEmpty { Text("No topics").foregroundStyle(.secondary) } }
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
