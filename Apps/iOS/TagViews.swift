import IndexKit
import SwiftUI

/// A tag's icon: white on blue for one at the top level, blue on a pale ground for one nested in
/// another, so the levels can be told apart at a glance.
private struct TagBadge: View {
    let isNested: Bool
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 26

    var body: some View {
        Image(systemName: "tag.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(isNested ? Color.accentColor : .white)
            .frame(width: size, height: size)
            .background(isNested ? Color.accentColor.opacity(0.15) : .accentColor, in: .rect(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Every tag: as the vault arranges them, each opening out to those nested in it, then those
/// with no place yet. In a vault that doesn't arrange them, those nested with slashes. Each
/// level in the order chosen.
struct TagsScreen: View {
    @EnvironmentObject private var store: PhoneStore
    /// The tags opened out, by name in lower case, a line each. Kept on the phone.
    @AppStorage("tagsOpen") private var opened = ""
    @AppStorage("tagSort") private var order = TagSort.name

    /// A tag in the list, by the way down to it.
    private struct Row: Identifiable {
        let tag: String, depth: Int, hasNested: Bool, isOpen: Bool
        let id: String
    }

    var body: some View {
        List {
            if store.arrangesTags { arranged } else { slashed }
        }
        .pageTitle("Tags")
        .overlay { if store.tagTotal == 0 { ContentUnavailableView("No tags", systemImage: "tag") } }
    }

    @ViewBuilder private var arranged: some View {
        let open = Set(opened.split(separator: "\n").map(String.init)), unplaced = store.sorted(tags: store.unplacedTags, by: order)
        Section {
            ForEach(rows(store.tagTree.children(of: nil) + store.tagTree.stranded, under: [], open: open)) { row in
                link(row.tag, title: row.tag, count: store.tagCount(row.tag), depth: row.depth) {
                    // (An arrow's room is kept for every tag, so the counts line up.)
                    if row.hasNested {
                        Button { toggle(row.tag, open: open) } label: {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(row.isOpen ? 90 : 0))
                                // (Tapped well past its edges, so its row's no taller than one without.)
                                .frame(width: 28, height: 22)
                                .contentShape(Rectangle().inset(by: -11))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(row.isOpen ? "Fold \(row.tag)" : "Unfold \(row.tag)")
                    } else { Color.clear.frame(width: 28, height: 1) }
                }
            }
        }
        if !unplaced.isEmpty {
            Section("Not placed yet") {
                ForEach(unplaced, id: \.self) { tag in
                    link(tag, title: tag, count: store.tagCount(tag), depth: 0) { Color.clear.frame(width: 28, height: 1) }
                }
            }
        }
    }

    @ViewBuilder private var slashed: some View {
        let counts = Dictionary(store.tags.map { ($0.tag, $0.count) }, uniquingKeysWith: { first, _ in first })
        let nested = Dictionary(grouping: store.tags.map(\.tag)) { ($0 as NSString).deletingLastPathComponent }
        ForEach(walk(nested, from: ""), id: \.self) { tag in
            link(tag, title: (tag as NSString).lastPathComponent, count: counts[tag] ?? 0, depth: tag.split(separator: "/").count - 1) { EmptyView() }
        }
    }

    private func walk(_ nested: [String: [String]], from parent: String) -> [String] {
        store.sorted(tags: nested[parent] ?? [], by: order).flatMap { [$0] + walk(nested, from: $0) }
    }

    /// A tag's row: its name, and how many notes are about it, or sorted by when they were last
    /// edited, when that was.
    private func link(_ tag: String, title: String, count: Int, depth: Int, @ViewBuilder arrow: () -> some View) -> some View {
        NavigationLink(value: Route.tag(tag)) {
            HStack(spacing: 8) {
                TagBadge(isNested: depth > 0)
                Text(title).fontWeight(depth == 0 ? .semibold : .regular)
                Spacer(minLength: 8)
                if order == .edited {
                    if let date = store.tagEdited(tag) { Text(HomeScreen.day(for: date)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize() }
                } else if count > 0 { // (None are about one that's only mentioned.)
                    Text("\(count)").foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
                }
                arrow()
            }
            .padding(.leading, CGFloat(depth) * 24)
        }
        // (The arrow at the right opens a tag out, so none that means "go".)
        .navigationLinkIndicatorVisibility(.hidden)
        .homePlaceMenu(.tag(tag))
    }

    private func rows(_ tags: [String], under path: [String], open: Set<String>) -> [Row] {
        store.sorted(tags: tags.filter { !path.contains($0) }, by: order).flatMap { tag -> [Row] in
            let nested = store.tagTree.children(of: tag), isOpen = open.contains(tag.lowercased())
            return [Row(tag: tag, depth: path.count, hasNested: !nested.isEmpty, isOpen: isOpen, id: (path + [tag]).joined(separator: "\n"))]
                + (isOpen ? rows(nested, under: path + [tag], open: open) : [])
        }
    }

    private func toggle(_ tag: String, open: Set<String>) {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .default) {
            opened = open.symmetricDifference([tag.lowercased()]).sorted().joined(separator: "\n")
        }
    }
}

/// How the list of tags is sorted, and opening or closing all of it, at its top right.
struct TagsMenu: View {
    @EnvironmentObject private var store: PhoneStore
    @AppStorage("tagsOpen") private var opened = ""
    @AppStorage("tagSort") private var order = TagSort.name

    var body: some View {
        Menu("Sort by", systemImage: "arrow.up.arrow.down") {
            Picker("Sort by", selection: $order) {
                Text("Name").tag(TagSort.name)
                Text("Most notes").tag(TagSort.notes)
                Text("Last edited").tag(TagSort.edited)
            }
            .pickerStyle(.inline)
            if store.arrangesTags {
                Section {
                    Button("Open all", systemImage: "chevron.down") {
                        let tree = store.tagTree
                        opened = tree.names.filter { !tree.children(of: $0).isEmpty }.map { $0.lowercased() }.sorted().joined(separator: "\n")
                    }
                    Button("Close all", systemImage: "chevron.right") { opened = "" }.disabled(opened.isEmpty)
                }
            }
        }
        .menuOrder(.fixed)
    }
}

/// The tags nested in one, on its page, as chips: a different shape from its notes. Three lines
/// of them, and the rest when asked for.
struct TagChips: View {
    @EnvironmentObject private var store: PhoneStore
    let tags: [String]
    @State private var showsAll = false
    @State private var width: CGFloat = 0

    private static let gap: CGFloat = 8, lines = 3

    var body: some View {
        let count = showsAll ? tags.count : fitting
        ChipFlow(gap: Self.gap) {
            ForEach(tags.prefix(count), id: \.self, content: chip)
            if count < tags.count {
                Button { showsAll = true } label: {
                    Text(showAll).font(.subheadline).foregroundStyle(Color.accentColor).padding(.horizontal, 6).frame(minHeight: 34)
                }
                .buttonStyle(.borderless)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var showAll: String { "Show all \(tags.count)" }

    private func chip(_ tag: String) -> some View {
        let count = store.tagCount(tag)
        // (As home's tiles are, for each to have a menu of its own.)
        return Menu { HomePlaceButton(place: .tag(tag)) } label: {
            HStack(spacing: 5) {
                Text(tag).lineLimit(1)
                if count > 0 { Text("\(count)").opacity(0.65).monospacedDigit() }
                if hasNested(tag) { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).opacity(0.65).accessibilityLabel("Has nested tags") }
            }
            .font(.subheadline)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(Color.accentColor.opacity(0.13), in: .capsule)
            .contentShape(.capsule)
        }
        primaryAction: { store.linkedRoute = .tag(tag) }
        .buttonStyle(.plain)
    }

    private func hasNested(_ tag: String) -> Bool { !store.tagTree.children(of: tag).isEmpty }

    /// How many fit in the lines there are, with room to ask for the rest.
    private var fitting: Int {
        // (Not known until it's been laid out: as many as could, so it doesn't jump.)
        guard width > 0 else { return min(tags.count, 6) }
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        func measure(_ text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
        let widths = tags.map { tag -> CGFloat in
            let count = store.tagCount(tag)
            return min(width, 24 + measure(tag) + (count > 0 ? 5 + measure("\(count)") : 0) + (hasNested(tag) ? 5 + font.pointSize * 0.7 : 0) + 1)
        }
        let more = measure(showAll) + 13
        /// Whether chips this wide go in the lines there are.
        func fits(_ widths: [CGFloat]) -> Bool {
            var x: CGFloat = 0, line = 1
            for chip in widths {
                if x > 0, x + chip > width { (x, line) = (0, line + 1) }
                x += chip + Self.gap
            }
            return line <= Self.lines
        }
        if fits(widths) { return tags.count }
        return (1..<max(tags.count, 2)).last { fits(widths.prefix($0) + [more]) } ?? 1
    }
}

/// Views one after another, on as many lines as they need.
struct ChipFlow: Layout {
    let gap: CGFloat
    /// Between lines, if not the same.
    var lineGap: CGFloat?

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + (lineGap ?? gap), 0) }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + gap
            line = max(line, size.height)
            widest = max(widest, x - gap)
        }
        return (frames, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, in: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, view) in zip(arrange(subviews, in: bounds.width).frames, subviews) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}
