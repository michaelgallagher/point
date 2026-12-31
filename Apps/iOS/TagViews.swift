import IndexKit
import SwiftUI

/// The arrow at the left of a tag that opens it out to those nested in it, as in an outline: next
/// to what it's about, and out of the way of a count or a switch at the right. Its room is kept
/// for a tag with none in it (`isOpen` nil), so the names line up.
struct TagArrow: View {
    let tag: String
    let isOpen: Bool?
    let toggle: () -> Void

    var body: some View {
        if let isOpen {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    // (Blue, as the system's own are: it does something other than its row does.)
                    .foregroundStyle(Color.accentColor)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 16, height: 22)
                    // (Tapped well past its edges, so its row's no taller than one without.)
                    .contentShape(Rectangle().inset(by: -14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Fold \(tag)" : "Unfold \(tag)")
        } else {
            Color.clear.frame(width: 16, height: 1)
        }
    }
}

/// How the lists of tags are laid out: each tag at the top level is a card of its own, with those
/// open in it, so what's nested in what is plain to see.
enum TagLayout {
    /// Between the cards.
    static let gap: CGFloat = 10
    static let indent: CGFloat = 24

    /// Rows, each with how deep it is, split at each at the top level.
    static func cards<Row>(_ rows: [Row], depth: (Row) -> Int) -> [[Row]] {
        rows.reduce(into: []) { cards, row in
            if depth(row) == 0 || cards.isEmpty { cards.append([row]) } else { cards[cards.count - 1].append(row) }
        }
    }

    /// Where the line under a row starts: at the name of whichever is less nested, it or the one
    /// below it. (From its own, the line over a less nested one started too far in.)
    static func line(under depth: Int, next: Int?, arrow: Bool = true) -> CGFloat {
        CGFloat(min(depth, next ?? depth)) * indent + (arrow ? 24 : 0)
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
        ForEach(TagLayout.cards(rows(store.tagTree.children(of: nil) + store.tagTree.stranded, under: [], open: open)) { $0.depth }, id: \.[0].id) { card in
            Section {
                ForEach(Array(card.enumerated()), id: \.element.id) { place, row in
                    link(row.tag, title: row.tag, count: store.tagCount(row.tag), depth: row.depth) {
                        TagArrow(tag: row.tag, isOpen: row.hasNested ? row.isOpen : nil) { toggle(row.tag, open: open) }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { _ in TagLayout.line(under: row.depth, next: place + 1 < card.count ? card[place + 1].depth : nil) }
                }
            }
        }
        .listSectionSpacing(TagLayout.gap)
        if !unplaced.isEmpty {
            Section("Not placed yet") {
                ForEach(unplaced, id: \.self) { tag in
                    link(tag, title: tag, count: store.tagCount(tag), depth: 0) { TagArrow(tag: tag, isOpen: nil) {} }
                }
            }
        }
    }

    @ViewBuilder private var slashed: some View {
        let counts = Dictionary(store.tags.map { ($0.tag, $0.count) }, uniquingKeysWith: { first, _ in first })
        let nested = Dictionary(grouping: store.tags.map(\.tag)) { ($0 as NSString).deletingLastPathComponent }
        ForEach(TagLayout.cards(walk(nested, from: ""), depth: depth), id: \.[0]) { card in
            Section {
                ForEach(Array(card.enumerated()), id: \.element) { place, tag in
                    link(tag, title: (tag as NSString).lastPathComponent, count: counts[tag] ?? 0, depth: depth(tag)) { EmptyView() }
                        .alignmentGuide(.listRowSeparatorLeading) { _ in TagLayout.line(under: depth(tag), next: place + 1 < card.count ? depth(card[place + 1]) : nil, arrow: false) }
                }
            }
        }
        .listSectionSpacing(TagLayout.gap)
    }

    private func depth(_ tag: String) -> Int { tag.split(separator: "/").count - 1 }

    private func walk(_ nested: [String: [String]], from parent: String) -> [String] {
        store.sorted(tags: nested[parent] ?? [], by: order).flatMap { [$0] + walk(nested, from: $0) }
    }

    /// A tag's row: its name, and how many notes are about it, or sorted by when they were last
    /// edited, when that was.
    private func link(_ tag: String, title: String, count: Int, depth: Int, @ViewBuilder arrow: () -> some View) -> some View {
        NavigationLink(value: Route.tag(tag)) {
            HStack(spacing: 8) {
                arrow()
                Text(title).fontWeight(depth == 0 ? .semibold : .regular)
                Spacer(minLength: 8)
                if order == .edited {
                    if let date = store.tagEdited(tag) { Text(HomeScreen.day(for: date)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize() }
                } else if count > 0 { // (None are about one that's only mentioned.)
                    Text("\(count)").foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
                }
            }
            .padding(.leading, CGFloat(depth) * TagLayout.indent)
        }
        // (An arrow opens a tag out, so none that means "go".)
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

/// Opens every tag out, or closes them all if any is open: at the top right of a list of tags.
struct OpenAllButton: View {
    let isAnyOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(isAnyOpen ? "Close all" : "Open all", systemImage: isAnyOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical") {
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .default, toggle)
        }
    }
}

/// The tags page's, left of its sorting.
struct TagsOpenButton: View {
    @EnvironmentObject private var store: PhoneStore
    @AppStorage("tagsOpen") private var opened = ""

    var body: some View {
        let tree = store.tagTree, open = Set(opened.split(separator: "\n").map(String.init))
        // (Any in sight: one open inside a closed one isn't.)
        let top = (tree.children(of: nil) + tree.stranded).filter { !tree.children(of: $0).isEmpty }
        if store.arrangesTags, !top.isEmpty {
            let isAnyOpen = top.contains { open.contains($0.lowercased()) }
            OpenAllButton(isAnyOpen: isAnyOpen) {
                opened = isAnyOpen ? "" : tree.names.filter { !tree.children(of: $0).isEmpty }.map { $0.lowercased() }.sorted().joined(separator: "\n")
            }
        }
    }
}

/// How the list of tags is sorted, at its top right.
struct TagsMenu: View {
    @AppStorage("tagSort") private var order = TagSort.name

    var body: some View {
        Menu("Sort by", systemImage: "arrow.up.arrow.down") {
            Picker("Sort by", selection: $order) {
                Text("Name").tag(TagSort.name)
                Text("Most notes").tag(TagSort.notes)
                Text("Last edited").tag(TagSort.edited)
            }
            .pickerStyle(.inline)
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
