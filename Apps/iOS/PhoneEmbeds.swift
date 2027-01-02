import EditorKit
import IndexKit
import MarkdownKit
import SwiftUI
import VaultKit

extension Notification.Name {
    /// What notes embed has changed (an image arrived, a list found more or fewer notes): open
    /// notes restyle, so the room made for them fits.
    static let phoneEmbedsChanged = Notification.Name("phoneEmbedsChanged")
}

/// What notes show of other files on the phone, as on the Mac: the vault's images and web
/// images (kept in the cache), and lists, in the list note itself and embedded in others.
@MainActor
final class PhoneEmbeds: ObservableObject {
    weak var store: PhoneStore?

    /// The vault's images, wherever they are, as the scan found them.
    var images: [VaultImage] = [] {
        didSet {
            let byName = VaultImages.byName(images)
            let changed = Set(byName.keys) != Set(imagesByName.keys)
            imagesByName = byName
            if changed { changedSoon() }
        }
    }
    private var imagesByName: [String: VaultImage] = [:]

    // MARK: Images

    /// Where the image an embed in a note names is, if it's here: in the vault (downloaded from
    /// iCloud), or a web image already kept. One that isn't yet is fetched, and notes restyle
    /// when it arrives.
    func imageURL(for target: String, from noteID: Note.ID) -> URL? {
        if WebImageCache.isWeb(target) { return webImageURL(target) }
        guard let root = store?.root, let image = VaultImages.resolve(target, from: noteID, images: imagesByName, root: root) else { return nil }
        guard image.isDownloaded else {
            try? FileManager.default.startDownloadingUbiquitousItem(at: image.url)
            return nil
        }
        return image.url
    }

    private var webImagesLoading: Set<URL> = []
    private var webImagesFailed: Set<URL> = []

    private func webImageURL(_ target: String) -> URL? {
        guard let address = URL(string: target) ?? target.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init) else { return nil }
        let cache = WebImageCache.standard
        if let file = cache.cached(address) { return file }
        guard !webImagesLoading.contains(address), !webImagesFailed.contains(address) else { return nil }
        webImagesLoading.insert(address)
        Task {
            do {
                _ = try await cache.load(address)
                changedSoon()
            } catch {
                webImagesFailed.insert(address)
            }
            webImagesLoading.remove(address)
        }
        return nil
    }

    /// The image being looked at, full screen, after a tap on it in a note.
    @Published var shownImage: URL?

    // MARK: Lists

    /// What each note read as a list is (nil: not one), as of its file's date.
    private var listsRead: [Note.ID: (modified: Date, list: ListDefinition?)] = [:]
    private var readingLists: Set<Note.ID> = []
    /// What each query last found, and as of which index update.
    private var queryResults: [NoteQuery: (update: Int, ids: [Note.ID])] = [:]
    private var runningQueries: Set<NoteQuery> = []
    /// The queries of lists embedded or written in notes, whose room changes with what they
    /// find, and the most rows any of them shows.
    private var embeddedQueries: [NoteQuery: Int] = [:]

    /// The list a note is, if it is one: read off the main thread, notes restyling once it's known.
    func listDefinition(of id: Note.ID) -> ListDefinition? {
        guard let note = store?.note(id) else { return nil }
        let read = listsRead[id]
        if read?.modified != note.modified, readingLists.insert(id).inserted {
            let url = note.url, modified = note.modified
            Task {
                let list = await Task.detached(priority: .userInitiated) {
                    (try? NoteReader.read(contentsOf: url)).flatMap { ListDefinition(frontmatter: Frontmatter.parse($0)) }
                }.value
                readingLists.remove(id)
                let changed = listsRead[id]?.list != list
                listsRead[id] = (modified, list)
                if changed { changedSoon() }
            }
        }
        return read?.list
    }

    /// The notes a query finds, in its order: what it last found at once (nil the first time),
    /// asked again in the background when the index has changed since. Never waits on the index.
    func noteIDs(matching query: NoteQuery) -> [Note.ID]? {
        guard let store else { return nil }
        let cached = queryResults[query]
        let update = store.indexUpdates
        if cached?.update != update, let index = store.searchIndex, runningQueries.insert(query).inserted {
            Task {
                let ids = try? await index.notes(matching: query)
                runningQueries.remove(query)
                guard let ids else { return }
                let before = queryResults[query]?.ids
                queryResults[query] = (update, ids)
                guard before != ids else { return }
                objectWillChange.send()
                // Restyled only if the rows shown, or whether there are more, have changed.
                if let rows = embeddedQueries[query], before.map({ min($0.count, rows + 1) }) != min(ids.count, rows + 1) { changedSoon() }
            }
        }
        return cached?.ids
    }

    /// Some properties' values, by note then by property name in lowercase, and the index update
    /// each note's are from; by the properties asked for.
    private var valuesRead: [[String]: (updates: [Note.ID: Int], values: [Note.ID: [String: [String]]])] = [:]
    private var readingValues: Set<[String]> = []

    /// The values of a list's columns for some of its notes: what was last read at once (nil the
    /// first time), read again in the background when the index has changed since, as with
    /// `noteIDs`.
    func values(of columns: [String], for ids: [Note.ID]) -> [Note.ID: [String: [String]]]? {
        let names = columns.filter { ListDefinition.field(named: $0) == nil }.map { $0.lowercased() }
        guard let store, !names.isEmpty, !ids.isEmpty else { return [:] }
        let update = store.indexUpdates, read = valuesRead[names]
        if ids.contains(where: { read?.updates[$0] != update }), let index = store.searchIndex, readingValues.insert(names).inserted {
            Task {
                let found = (try? await index.propertyValues(names, of: ids)) ?? [:]
                readingValues.remove(names)
                var next = valuesRead[names] ?? ([:], [:])
                let isNew = ids.contains { next.updates[$0] == nil || next.values[$0] != found[$0] }
                for id in ids { (next.updates[id], next.values[id]) = (update, found[id]) }
                valuesRead[names] = next
                guard isNew else { return }
                objectWillChange.send()
                // (They can take more lines, or fewer.)
                if !embeddedQueries.isEmpty { changedSoon() }
            }
        }
        return read?.values
    }

    /// The list note an embed names, if it's a list (and not the note itself).
    func embeddedList(_ target: String, from sourceID: Note.ID) -> (id: Note.ID, list: ListDefinition)? {
        guard let notes = store?.notes,
              let note = LinkResolver(notes: notes).resolve(wikiTarget: target, from: sourceID), note.id != sourceID,
              let list = listDefinition(of: note.id) else { return nil }
        return (note.id, list)
    }

    /// How tall the block drawn for `![[target]]` is, `width` across, if it's a list: nil until
    /// that's known.
    func listEmbedHeight(_ target: String, from sourceID: Note.ID, width: CGFloat) -> CGFloat? {
        guard let (_, list) = embeddedList(target, from: sourceID) else { return nil }
        embeddedQueries[list.query] = max(embeddedQueries[list.query] ?? 0, PhoneListView.embedLimit)
        return height(of: list, limit: PhoneListView.embedLimit, isBlock: false, width: width)
    }

    /// How tall the block drawn for a `list` block in a note is, showing `rows` of what it
    /// finds: nil if the block doesn't read as a list, so it shows as code. Until what it finds
    /// is known, the room for none, so its lines don't show for a moment first.
    func listBlockHeight(_ body: String, rows: Int, width: CGFloat) -> CGFloat? {
        guard let list = ListDefinition(block: body) else { return nil }
        embeddedQueries[list.query] = max(embeddedQueries[list.query] ?? 0, rows)
        let height = height(of: list, limit: rows, isBlock: true, width: width)
        return (height ?? PhoneListView.summaryHeight + PhoneListView.countHeight + PhoneListView.rowHeight) + PhoneListBlockView.insetY * 2
    }

    /// What a list's height depends on.
    private struct HeightKey: Hashable {
        let query: NoteQuery, columns: [String], limit: Int, isBlock: Bool, width: CGFloat
        let textSize: UIContentSizeCategory, count: Int, titles: [String], values: [[String: [String]]], layout: ListRowLayout
    }
    private var heights: [HeightKey: CGFloat] = [:]
    /// How wide a list turned out to be, where it's narrower than the text (indented, say).
    private struct WidthKey: Hashable { let query: NoteQuery, isBlock: Bool, width: CGFloat }
    private var drawnWidths: [WidthKey: CGFloat] = [:]

    /// How tall a list in a note is, its rows as tall as their words need: laid out off screen,
    /// and kept, as it's asked for on every change to the note. Nil until what it shows is known,
    /// so its room is made once.
    private func height(of list: ListDefinition, limit: Int, isBlock: Bool, width: CGFloat) -> CGFloat? {
        guard let store, width > 0, let ids = noteIDs(matching: list.query) else { return nil }
        let shown = Array(ids.prefix(rowsShown(of: ids.count, limit: limit)))
        guard let values = values(of: list.columns, for: shown) else { return nil }
        let width = drawnWidths[WidthKey(query: list.query, isBlock: isBlock, width: width)] ?? width
        let key = HeightKey(query: list.query, columns: list.columns, limit: limit, isBlock: isBlock, width: width,
                            textSize: UIApplication.shared.preferredContentSizeCategory, count: ids.count,
                            titles: shown.map { store.note($0)?.title ?? "" }, values: shown.map { values[$0] ?? [:] },
                            layout: ListRowLayout(columns: list.columns, in: store.listVocabulary))
        if let height = heights[key] { return height }
        var view = PhoneListView(embeds: self, list: list, limit: limit, open: { _ in })
        // (A line each, whatever they say.)
        if isBlock { (view.edit, view.unfold, view.newNote) = ({}, { _ in }, (" ", {})) } else { view.name = " " }
        let sized = view.environment(\.dynamicTypeSize, DynamicTypeSize(key.textSize) ?? .large)
        let height = ceil(UIHostingController(rootView: sized).sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        if heights.count > 200 { heights = [:] }
        heights[key] = height
        return height
    }

    /// A list in a note was drawn `drawn` wide, in text `width` across: if that's narrower, its
    /// room is worked out again. (The narrowest, so the same list twice in a note settles.)
    func drew(_ list: ListDefinition, isBlock: Bool, width: CGFloat, drawn: CGFloat) {
        let key = WidthKey(query: list.query, isBlock: isBlock, width: width)
        guard drawn > 0, drawn < (drawnWidths[key] ?? width) - 0.5 else { return }
        drawnWidths[key] = drawn
        changedSoon()
    }

    // MARK: Telling notes

    private var isQueued = false

    /// Restyles open notes, once, soon.
    func changedSoon() {
        guard !isQueued else { return }
        isQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.isQueued = false
            NotificationCenter.default.post(name: .phoneEmbedsChanged, object: nil)
        }
    }
}

/// A list's notes on the phone: how many, then a row for each, tapped to open: its title, the
/// columns the list shows on a line under it, and at the right a status as a chip and a rating
/// as a star (`ListRowLayout`). Titles and columns wrap to as many lines as they need.
struct PhoneListView: View {
    @ObservedObject var embeds: PhoneEmbeds
    let list: ListDefinition
    /// How many rows show, and what the rest are.
    let limit: Int
    /// Opens a note; with nil, the list's own note (from "Show all").
    let open: (Note.ID?) -> Void
    /// Says how tall it is, as what it finds changes.
    var onHeight: ((CGFloat) -> Void)?
    var onWidth: ((CGFloat) -> Void)?
    /// A row at its foot that makes a note to be in it ("New book"): a list note's own list.
    var newNote: (title: String, make: () -> Void)?
    /// Opens the list's filters, from a line at its top saying what it is ("In Reading ·
    /// format is Book · by published"), with a filter button at its end. Without it, no line.
    var edit: (() -> Void)?
    /// A list note's own list: the line says all of it, however long, with no button of its own
    /// (that's in the bar at the top).
    var saysAll = false
    /// A list embedded from a note of its own: its name, at its top, which opens it.
    var name: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    static let embedLimit = 10
    /// A row's words from the card's edges.
    static let inset: CGFloat = 16
    // As tall as the text needs at the size it's set to, and these at the usual one.
    static var summaryHeight: CGFloat { max(34, line(.subheadline) + 14) }
    static var countHeight: CGFloat { max(26, line(.footnote) + 10) }
    static var rowHeight: CGFloat { max(44, line(.body) + 20) }
    static var detailedRowHeight: CGFloat { max(60, line(.body) + line(.subheadline) + 20) }
    static var moreHeight: CGFloat { max(40, line(.subheadline) + 20) }
    private static func line(_ style: UIFont.TextStyle) -> CGFloat { ceil(UIFont.preferredFont(forTextStyle: style).lineHeight) }

    /// Unfolds it in place to show this many rows, rather than opening the list: a list written
    /// in a note, which has no note of its own to open. With it, "Show all" and "Show more"
    /// unfold, and "Show fewer" folds it to the first 10 again.
    var unfold: ((Int) -> Void)?
    static let unfoldStep = 50

    /// Whether it shows "Show fewer": unfolded, with more than the first 10 to fold away.
    static func canFold(count: Int, limit: Int) -> Bool { limit > embedLimit && count > embedLimit }

    var body: some View {
        let found = embeds.noteIDs(matching: list.query)
        let fitting = rowsShown(of: found?.count ?? 0, limit: limit)
        let read = embeds.values(of: list.columns, for: Array((found ?? []).prefix(fitting)))
        // (Shown once their values are known too, so rows don't grow as those come.)
        let ids = read == nil ? nil : found, values = read ?? [:]
        let shown = Array((ids ?? []).prefix(fitting)).compactMap { embeds.store?.note($0) }
        let layout = embeds.store.map { ListRowLayout(columns: list.columns, in: $0.listVocabulary) }
        let dates = Set((layout?.details ?? []).filter { embeds.store?.listVocabulary.kind(ofProperty: $0) == .date })
        VStack(alignment: .leading, spacing: 0) {
            if let edit { summaryLine(edit) }
            let count = Text(ids.map { $0.count == 1 ? "1 note" : "\($0.count) notes" } ?? " ")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let name {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { open(nil) } label: {
                        Label(name, systemImage: "list.bullet").font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityHint("Opens the list")
                    count.fixedSize()
                }
                .frame(height: Self.summaryHeight, alignment: .leading)
            } else {
                count.frame(height: Self.countHeight, alignment: .topLeading)
            }
            // As the app's own lists: on a card, pale grey as the note's white.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, note in
                    Button { open(note.id) } label: {
                        row(note, values: values[note.id] ?? [:], layout: layout, dates: dates)
                            .padding(.vertical, 9)
                                .padding(.horizontal, Self.inset)
                            .frame(maxWidth: .infinity, minHeight: list.columns.isEmpty ? Self.rowHeight : Self.detailedRowHeight, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { if index > 0 { Divider().padding(.horizontal, Self.inset) } }
                }
                if let newNote {
                    Button(action: newNote.make) {
                        Label(newNote.title, systemImage: "plus")
                            .foregroundStyle(.tint)
                            .padding(.horizontal, Self.inset)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(height: Self.rowHeight)
                    .overlay(alignment: .top) { if !shown.isEmpty { Divider().padding(.horizontal, Self.inset) } }
                }
                if let ids, let unfold {
                    if ids.count > fitting || Self.canFold(count: ids.count, limit: limit) {
                        HStack(spacing: 20) {
                            if ids.count > fitting {
                                Button(limit == Self.embedLimit ? "Show all \(ids.count)" : "Show more") {
                                    unfold(limit == Self.embedLimit ? Self.unfoldStep : limit + Self.unfoldStep)
                                }
                            }
                            if Self.canFold(count: ids.count, limit: limit) {
                                Button("Show fewer") { unfold(Self.embedLimit) }
                            }
                        }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: Self.moreHeight, alignment: .leading)
                        .padding(.horizontal, Self.inset)
                        .overlay(alignment: .top) { Divider().padding(.horizontal, Self.inset) }
                    }
                } else if let ids, ids.count > fitting {
                    Button("Show all \(ids.count)") { open(nil) }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: Self.moreHeight, alignment: .leading)
                        .padding(.horizontal, Self.inset)
                        .overlay(alignment: .top) { Divider().padding(.horizontal, Self.inset) }
                }
            }
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 24, style: .continuous))
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            onHeight?(size.height)
            onWidth?(size.width)
        }
    }

    /// What the list is, in a line, cut short if it's long, and a filter button: a tap
    /// anywhere on it opens the filters.
    private func summaryLine(_ edit: @escaping () -> Void) -> some View {
        Button(action: edit) {
            HStack(spacing: 8) {
                Text(embeds.store?.listVocabulary.summary(of: list) ?? "")
                    .foregroundStyle(.secondary)
                    .lineLimit(saysAll ? nil : 1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !saysAll {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .imageScale(.large)
                        .foregroundStyle(.tint)
                }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: saysAll)
        .padding(.bottom, saysAll ? 10 : 0)
        .frame(height: saysAll ? nil : Self.summaryHeight, alignment: .top)
        .accessibilityLabel("Filters")
        .accessibilityValue(embeds.store?.listVocabulary.summary(of: list) ?? "")
    }

    /// `dates`: the columns that are properties holding dates.
    private func row(_ note: Note, values: [String: [String]], layout: ListRowLayout?, dates: Set<String>) -> some View {
        let status = layout?.chip.map { value(of: $0, for: note, values: values) } ?? "", rating = layout?.rating.map { value(of: $0, for: note, values: values) } ?? ""
        let stars = ListRowLayout.shown(rating: rating)
        // At the largest sizes there's no room beside the title: all of it goes under.
        let isWide = !typeSize.isAccessibilitySize
        let under = (isWide ? [] : [status, stars.map { $0 + " ★" } ?? rating]) + (layout?.details ?? []).map { labelled($0, for: note, values: values, isDate: dates.contains($0)) }
        // (A dot stays with what it follows, rather than starting a line.)
        let details = under.filter { !$0.isEmpty }.joined(separator: "\u{00A0}· ")
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                // (Blue, as links are everywhere in a note.)
                Text(note.title)
                    .foregroundStyle(.tint)
                if !details.isEmpty {
                    Text(details)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            if isWide, !status.isEmpty || !rating.isEmpty {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    if !status.isEmpty { StatusChip(status: status) }
                    if let stars {
                        HStack(spacing: 3) {
                            Text(stars).monospacedDigit()
                            Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange)
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Rated \(stars)")
                    } else if !rating.isEmpty {
                        Text(rating).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            }
        }
    }

    /// A column's value, a date with what it's the date of ("Due 4 Jan 2027"), as there's no
    /// heading to say.
    private func labelled(_ column: String, for note: Note, values: [String: [String]], isDate: Bool) -> String {
        let value = value(of: column, for: note, values: values)
        guard !value.isEmpty else { return "" }
        switch ListDefinition.field(named: column) {
        case .created: return "Created " + value
        case .modified: return "Edited " + value
        case .title, .folder: return value
        case nil: return isDate ? column.prefix(1).uppercased() + column.dropFirst() + " " + value : value
        }
    }

    private func value(of column: String, for note: Note, values: [String: [String]]) -> String {
        switch ListDefinition.field(named: column) {
        case .title: return note.title
        case .folder: return note.id.contains("/") ? (note.id as NSString).deletingLastPathComponent : "Vault root"
        case .created: return note.created.formatted(date: .abbreviated, time: .omitted)
        case .modified: return note.modified.formatted(date: .abbreviated, time: .omitted)
        case nil:
            return (values[column.lowercased()] ?? []).map { value in
                if value.hasPrefix("[["), value.hasSuffix("]]") {
                    return String(value.dropFirst(2).dropLast(2).split(separator: "|").last ?? "")
                }
                // A day (2025-02-10) as the phone writes it; a year (1969) stays as it is.
                guard value.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil else { return value }
                return PropertyDate.parse(value).map { $0.date.formatted(date: .abbreviated, time: .omitted) } ?? value
            }.joined(separator: ", ")
        }
    }
}

/// A status: blue for what's under way, grey for what's finished or put off, outlined for the
/// rest.
private struct StatusChip: View {
    let status: String

    var body: some View {
        let stage = ListRowLayout.stage(of: status)
        Text(status)
            .font(.footnote)
            .lineLimit(1)
            .foregroundStyle(stage == .underWay ? Color.accentColor.mix(with: .primary, by: 0.35) : stage == .over ? Color.secondary : Color.primary.opacity(0.75))
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(stage == .underWay ? Color.accentColor.opacity(0.15) : stage == .over ? Color(.tertiarySystemFill) : .clear, in: .capsule)
            .overlay { if stage == .other { Capsule().strokeBorder(Color(.systemGray3)) } }
            // (Only as wide as it is, or the title loses the room. A very long one is cut short.)
            .frame(width: status.count > 20 ? 140 : nil, alignment: .trailing)
            .fixedSize(horizontal: status.count <= 20, vertical: true)
    }
}

/// A list written in a note, as a `list` block, drawn in place of its lines, read only: its
/// first 10 notes, then Show all, which unfolds it in place (50 rows at a time), and Show
/// fewer, which folds it again; set apart from the note's text by its card.
/// Its filters open from the line at its top.
struct PhoneListBlockView: View {
    @ObservedObject var embeds: PhoneEmbeds
    let list: ListDefinition
    /// Which `list` block of the note it is, from 0.
    let index: Int
    @ObservedObject var rows: ListBlockRows
    let open: (Note.ID) -> Void
    let unfold: (Int) -> Void
    let edit: () -> Void
    /// Makes a note to be in it ("New book").
    let newNote: (title: String, make: () -> Void)
    let onWidth: (CGFloat) -> Void

    static let insetY: CGFloat = 6

    var body: some View {
        PhoneListView(embeds: embeds, list: list, limit: rows.rows(of: index), open: { if let id = $0 { open(id) } }, onWidth: onWidth, newNote: newNote, edit: edit, unfold: unfold)
            .padding(.vertical, Self.insetY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// How many rows each `list` block of an open note shows, by which block it is (from 0): the
/// first 10 unless unfolded. Kept while the note is open, not written in it.
@MainActor
final class ListBlockRows: ObservableObject {
    @Published private var rows: [Int: Int] = [:]
    func rows(of index: Int) -> Int { rows[index] ?? PhoneListView.embedLimit }
    func set(_ count: Int, of index: Int) { rows[index] = count == PhoneListView.embedLimit ? nil : count }
}
