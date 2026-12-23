import EditorKit
import IndexKit
import SwiftUI
import VaultKit

/// A note's topics, in its chip's popover: those it has, and the vault's to add, each with where
/// it is in the tree. A new one is a step of its own, which asks what it's part of, so it's
/// never made by a slip of typing.
struct TopicPicker: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    /// As the note writes them.
    let values: [String]
    /// Whether a new topic's being placed, when nothing else should show.
    @Binding var isPlacing: Bool
    let set: ([String]) -> Void
    @State private var typed = ""
    /// -1 for none: then Return, with nothing typed, is done.
    @State private var highlighted = -1
    @FocusState private var isTyping: Bool

    // A new topic's step.
    @State private var placing: String?
    @State private var parent: Parent?
    @State private var about = ""

    private enum Parent: Hashable { case top, topic(String) }
    private struct Row: Identifiable {
        let label: String
        var place = ""
        var symbol: String?
        let action: Action
        enum Action: Hashable { case add(String), begin(String), choose(Parent) }
        var id: Action { action }
    }

    private static let rowHeight: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let placing { place(placing) } else { find }
        }
        .onChange(of: placing) { _, new in isPlacing = new != nil }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugPicker"))) { note in
            // "type form", "new" (what's typed), "part Design", "add".
            let words = (note.object as? String ?? "").split(separator: " ", maxSplits: 1).map(String.init)
            switch words.first {
            case "type": typed = words[1]
            case "new": if let row = found.last { take(row) }
            case "part": parent = .topic(words[1])
            case "add": if let placing { add(placing) }
            default: break
            }
        }
        #endif
    }

    // MARK: Finding one

    private var having: [String] { values.map(TopicTree.name(in:)) }

    private var found: [Row] {
        let store = model.store, tree = store.topicTree, counts = store.topicCounts
        let name = TopicTree.cleaned(typed), low = name.lowercased(), has = Set(having.map { $0.lowercased() })
        guard !low.isEmpty else { return [] }
        // By the start of the name, then the start of a word in it, then anywhere: the most used first.
        func rank(_ topic: String) -> Int? {
            let topic = topic.lowercased()
            if topic == low { return 0 }
            if topic.hasPrefix(low) { return 1 }
            if topic.contains(" " + low) { return 2 }
            return topic.contains(low) ? 3 : nil
        }
        struct Match { let topic: String, rank: Int, count: Int }
        var matches: [Match] = []
        for topic in tree.names + store.unplacedTopics where !has.contains(topic.lowercased()) {
            if let rank = rank(topic) { matches.append(Match(topic: topic, rank: rank, count: counts[topic.lowercased()] ?? 0)) }
        }
        matches.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.count != b.count ? a.count > b.count : a.topic < b.topic
        }
        let near = matches.prefix(6).map(\.topic)
        var rows: [Row] = near.map { topic in
            Row(label: topic, place: tree.contains(topic) ? tree.path(to: topic).joined(separator: " › ") : "Not in the tree", action: .add(topic))
        }
        if !store.isTopic(name) {
            let new = name.prefix(1).uppercased() + name.dropFirst()
            rows.append(Row(label: "New topic “\(new)”…", symbol: "plus", action: .begin(new)))
        }
        return rows
    }

    @ViewBuilder private var find: some View {
        let rows = found
        if !values.isEmpty {
            PropertyFlow(spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    HStack(spacing: 3) {
                        Text(NoteKinds.shownValue(value)).lineLimit(1)
                        Button { set(values.enumerated().filter { $0.offset != index }.map(\.element)) } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 12, height: 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Remove")
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 5)
                    .frame(height: 21)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
            }
        }
        TextField(values.isEmpty ? "Find or add a topic" : "Add another", text: $typed)
            .textFieldStyle(.roundedBorder)
            .focused($isTyping)
            .onAppear { DispatchQueue.main.async { isTyping = true } }
            // The first is ready to take, unless all there is is making a new one: that waits
            // for ↓ or a click, as well as Return.
            .onChange(of: typed) { _, _ in
                if case .add? = found.first?.action { highlighted = 0 } else { highlighted = -1 }
            }
            .onSubmit {
                if rows.indices.contains(highlighted) { take(rows[highlighted]) } else if typed.isEmpty { dismiss() } else if rows.count == 1 { highlighted = 0 }
            }
            .onKeyPress(.downArrow) { move(1, among: rows.count) }
            .onKeyPress(.upArrow) { move(-1, among: rows.count) }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                TopicChoiceRow(label: row.label, place: row.place, symbol: row.symbol, isHighlighted: index == highlighted) { take(row) }
                    .frame(height: Self.rowHeight)
            }
        }
    }

    // MARK: Placing a new one

    /// What it may be part of: first the note's other topics and what they're part of, then the
    /// rest, those with the most notes first. By name, once something's typed.
    private var parents: [Row] {
        let tree = model.store.topicTree, counts = model.store.topicCounts, low = typed.lowercased().trimmingCharacters(in: .whitespaces)
        var seen: Set<String> = []
        let near = having.filter(tree.contains).flatMap { [tree.spelling($0) ?? $0] + tree.above($0) }
        let rest = (low.isEmpty ? tree.children(of: nil) : tree.names).sorted { a, b in
            let first = counts[a.lowercased()] ?? 0, second = counts[b.lowercased()] ?? 0
            return first != second ? first > second : a < b
        }
        let topics: [String] = (near + rest).filter { seen.insert($0.lowercased()).inserted && (low.isEmpty || $0.lowercased().contains(low)) }
        var rows: [Row] = topics.prefix(40).map { topic in
            Row(label: "Part of \(topic)", place: tree.path(to: topic).joined(separator: " › "), action: .choose(.topic(topic)))
        }
        if low.isEmpty { rows.append(Row(label: "Nothing: top level", action: .choose(.top))) }
        return rows
    }

    @ViewBuilder private func place(_ name: String) -> some View {
        let rows = parents
        Text("New topic: \(name)").font(.headline).lineLimit(1)
        Text("What is it part of?").foregroundStyle(.secondary)
        TextField("Find a topic", text: $typed)
            .textFieldStyle(.roundedBorder)
            .focused($isTyping)
            .onAppear { DispatchQueue.main.async { isTyping = true } }
            .onChange(of: typed) { _, new in highlighted = new.isEmpty ? -1 : 0 }
            .onSubmit { if rows.indices.contains(highlighted) { take(rows[highlighted]) } else if parent != nil { add(name) } }
            .onKeyPress(.downArrow) { move(1, among: rows.count) }
            .onKeyPress(.upArrow) { move(-1, among: rows.count) }
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        TopicChoiceRow(label: row.label, place: row.place, symbol: parent.map(Row.Action.choose) == row.action ? "checkmark" : nil,
                                       isHighlighted: index == highlighted) { take(row) }
                            .frame(height: Self.rowHeight)
                    }
                }
            }
            .frame(height: Self.rowHeight * 6)
            .onChange(of: highlighted) { _, index in if rows.indices.contains(index) { scroller.scrollTo(rows[index].id) } }
        }
        TextField("What is it? (optional)", text: $about)
            .textFieldStyle(.roundedBorder)
            .onSubmit { if parent != nil { add(name) } }
        HStack {
            Button("Back") { (placing, parent, typed) = (nil, nil, name) }
            Spacer()
            Button("Add topic") { add(name) }
                .buttonStyle(.borderedProminent)
                .disabled(parent == nil)
        }
        .controlSize(.small)
    }

    private func take(_ row: Row) {
        switch row.action {
        case .add(let topic):
            set(values + [model.store.writtenTopic(topic)])
            typed = ""
        case .begin(let name): (placing, parent, about, typed, highlighted) = (name, nil, "", "", -1)
        case .choose(let chosen): (parent, typed, highlighted) = (chosen, "", -1)
        }
    }

    /// In the tree first: if that can't be saved, the note's left as it is.
    private func add(_ name: String) {
        guard let parent else { return }
        let above: String? = if case .topic(let topic) = parent { topic } else { nil }
        let isSaved = model.store.changeTopics("Couldn’t add the topic") { tree in
            tree.put(name, in: above)
        }
        guard isSaved else { return }
        let line = about.trimmingCharacters(in: .whitespacesAndNewlines)
        if !line.isEmpty { model.store.writeNote(on: .topic(name), about: line) }
        set(values + ["[[\(name)]]"])
        (placing, self.parent, typed, highlighted) = (nil, nil, "", -1)
    }

    private func move(_ step: Int, among count: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        highlighted = highlighted < 0 ? (step > 0 ? 0 : count - 1) : (highlighted + step + count) % count
        return .handled
    }
}
