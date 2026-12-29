import IndexKit
import SwiftUI
import VaultKit

/// A note's frontmatter under its title: its properties (`NoteProperties`), then what the note's
/// related to. (Renaming properties and putting them in another order is done in the text, in
/// Markdown mode.)
struct PropertiesStrip: View {
    @EnvironmentObject private var model: VaultModel
    let frontmatter: Frontmatter
    @ObservedObject var session: EditorSession
    /// The side it's on, for opening what came before it there.
    let paneID: VaultModel.NotePane.ID
    /// Counts up as Tab leaves the title, for the properties to take the keyboard.
    let entries: Int

    static let chevronWidth: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: LightLook.now.headerGap ?? 8) {
            NoteProperties(frontmatter: frontmatter, session: session, store: model.store, entries: entries)

            if let key = frontmatter.repeatedKeys.first {
                Label("“\(key)” is here more than once, so Obsidian can’t read these properties. Remove one in either app.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            // Bookmarked, said between the properties and what's related.
            BookmarkReadout(store: model.store, note: session.note.id)
            // What's related to it, and what came before.
            // (Not on a topic's or person's page, which lists its notes itself.)
            if model.store.subject(of: session.note) == nil { RelatedReadout(connections: model.connections(for: session.note), model: model, paneID: paneID) }
        }
        .font(.body)
        .padding(.top, 8) // (Nothing below: the text has its own room above it.)
        .padding(.leading, 5) // Lines up with the title and the text, which are inset a little.
        .frame(maxWidth: model.store.textColumnWidth, alignment: .leading)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }
}

/// The line or the card, whichever is shown; and as one becomes the other, as tall as it's got
/// between the two.
private struct FoldingLayout: Layout {
    struct IsCard: LayoutValueKey { static let defaultValue = false }

    /// How tall each was last. The one that's gone isn't among the views laid out any more, and
    /// it's what the box grows or shrinks from.
    final class Heights: @unchecked Sendable { var card: CGFloat?, line: CGFloat? }

    /// 0 folded, 1 open.
    var openness: CGFloat
    let heights: Heights

    var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let asked = ProposedViewSize(width: proposal.width, height: nil)
        let card = subviews.last { $0[IsCard.self] }?.sizeThatFits(asked), line = subviews.last { !$0[IsCard.self] }?.sizeThatFits(asked)
        let width = proposal.width ?? max(card?.width ?? 0, line?.width ?? 0)
        guard let open = card?.height ?? heights.card ?? line?.height, let folded = line?.height ?? heights.line ?? card?.height else {
            return CGSize(width: width, height: 0)
        }
        return CGSize(width: width, height: folded + (open - folded) * openness)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let asked = ProposedViewSize(width: bounds.width, height: nil)
        for view in subviews {
            view.place(at: bounds.origin, proposal: asked)
            // (Kept here, at the width it's shown at, not as it's asked about other widths.)
            if view[IsCard.self] { heights.card = view.sizeThatFits(asked).height } else { heights.line = view.sizeThatFits(asked).height }
        }
    }
}

/// A note's properties, in a box: a card with a row for each, or the card folded into a line of
/// facts and tags. Which it starts as goes by the note's type (`PropertyFolding`).
struct NoteProperties: View {
    let frontmatter: Frontmatter
    @ObservedObject var session: EditorSession
    @ObservedObject var store: VaultStore
    let entries: Int
    /// A note with nothing to show: it's asked for its type.
    var isBare = false
    @StateObject private var topics = TopicSuggester()
    @StateObject private var people = PeopleSuggester()

    /// What the tags are worked out from anew: another note, its text arriving, or a new title.
    private struct TopicsKey: Hashable {
        let note: Note.ID, title: String, isLoaded: Bool
    }

    @State private var heights = FoldingLayout.Heights()

    /// The box's corner, as a note's card on a tag's page, and from its edges to a row's shading,
    /// the same all round, with the corner that follows the box's.
    private static let corner: CGFloat = 10, inset: CGFloat = 5
    static let rowCorner = corner - inset
    /// What's arriving fades in, and what it replaces goes at once: the two together are a smudge.
    private static let arriving = AnyTransition.asymmetric(insertion: .opacity, removal: .identity)

    var body: some View {
        let isOpen = session.unfoldsProperties || !isBare && store.opensProperties(of: frontmatter)
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        FoldingLayout(openness: isOpen ? 1 : 0, heights: heights) {
            if isOpen {
                PropertyCard(frontmatter: frontmatter, session: session, topics: topics, people: people, entries: entries)
                    .layoutValue(key: FoldingLayout.IsCard.self, value: true)
                    .transition(Self.arriving)
            } else {
                PropertyChipsRow(frontmatter: frontmatter, session: session, topics: topics, people: people, entries: entries, isBare: isBare)
                    // (Its words where the card's first row has them.)
                    .padding(.horizontal, PropertyCard.inset)
                    .padding(.vertical, PropertyCard.room + (PropertyCard.line - LightLook.headerLine) / 2)
                    .transition(Self.arriving)
            }
        }
        .padding(Self.inset)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color(nsColor: .separatorColor)).allowsHitTesting(false) }
        // As wide as the text, which is in from its column a little at both sides.
        .padding(.trailing, 5)
        // (The header has no animation but this: see `NoteHeaderHost`. The text keeps in step.)
        .animation(session.isFoldingProperties ? .easeOut(duration: EditorSession.foldingTime) : nil, value: isOpen)
        .task(id: TopicsKey(note: session.note.id, title: session.note.title, isLoaded: session.isLoaded)) {
            async let tags: Void = topics.work(out: session, store: store)
            async let names: Void = people.work(out: session, store: store)
            _ = await (tags, names)
        }
        .sheet(isPresented: Binding(get: { session.editingChoices != nil }, set: { if !$0 { session.editingChoices = nil } })) {
            if let key = session.editingChoices { ChoicesSheet(key: key) }
        }
    }
}

/// What a property can be: one of Obsidian's types, or one of Point's own kinds. The current
/// one is ticked. (A picker, as menus show its ticks; a checkmark image on a button didn't show.)
struct PropertyTypePicker: View {
    let property: Frontmatter.Property
    let session: EditorSession
    let model: VaultModel

    private enum ChosenType: Hashable {
        case base(PropertyType)
        case point(PointTypes.Kind)
    }

    var body: some View {
        let current = model.store.propertyTypes.type(of: property)
        let chosen = (model.store.pointTypes.definition(forKey: property.key)?.type).map(ChosenType.point) ?? .base(current)
        Picker("Property type", selection: Binding(get: { chosen }, set: { change(from: current, to: $0) })) {
            ForEach(PropertyType.choosable) { type in
                Text(type.name).tag(ChosenType.base(type))
            }
            Divider()
            ForEach(PointTypes.Kind.allCases) { kind in
                Text(kind.name).tag(ChosenType.point(kind))
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }

    /// Sets a property's type for the vault (as Obsidian keeps it, and Point's own kinds in
    /// Point's file), and carries this note's value over to it.
    private func change(from old: PropertyType, to chosen: ChosenType) {
        switch chosen {
        case .base(let type):
            model.store.setPointType(nil, forKey: property.key)
            guard type != old else { return }
            model.store.setPropertyType(type, forKey: property.key)
            session.setProperty(property.key, to: type.convert(PropertyValue.items(of: property, as: old), from: old), isList: type.isList)
        case .point(let kind):
            var definition = PointTypes.Definition(type: kind)
            switch kind {
            // The choices start as what the vault gives it already, most used first.
            case .choice: definition.choices = Array(model.store.propertyValueList(property.key).prefix(12).map(\.value))
            case .rating: definition.max = 5
            case .person, .note: break
            }
            if let existing = model.store.pointTypes.definition(forKey: property.key), existing.type == kind { return }
            model.store.setPointType(definition, forKey: property.key)
            let type = kind.baseType
            var values = type.convert(PropertyValue.items(of: property, as: old), from: old)
            // People are links to their notes.
            if kind == .person { values = values.map { PropertyLink.linkedName($0) == nil ? "[[\($0)]]" : $0 } }
            if type != old || kind == .person { session.setProperty(property.key, to: values, isList: type.isList) }
        }
    }
}

/// One property's value, edited to suit its type: text or a number in a field, a checkbox,
/// a date picker, or a list (tags included) as tokens. Values Point doesn't understand
/// (nested YAML) are shown but can only be changed in raw Markdown.
struct PropertyValue: View {
    @EnvironmentObject private var model: VaultModel
    let property: Frontmatter.Property
    let type: PropertyType
    /// One of Point's own kinds, if it has one.
    let kind: PointTypes.Definition?
    @ObservedObject var session: EditorSession
    /// The note's type's properties in order, to put one the note lacks in its place.
    var order: [String] = []

    private var isNested: Bool { !property.isList && property.values.isEmpty && property.range.length > property.key.count + 3 }

    /// The items of a list, however the note writes it: tags written on one line (`tags: a b`)
    /// or as one comma-separated value are split into their items.
    static func items(of property: Frontmatter.Property, as type: PropertyType) -> [String] {
        guard type.isList, !property.isList else { return property.values }
        let separators: Set<Character> = type == .tags ? [",", " "] : [","]
        return property.values.flatMap { $0.split(whereSeparator: { separators.contains($0) }) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { type == .tags && $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        if isNested {
            Text("Edit in Markdown")
                .foregroundStyle(.tertiary)
        } else if let kind {
            switch kind.type {
            case .choice:
                ChoiceValue(value: property.values.first ?? "",
                            choices: kind.choices ?? model.store.propertyValueList(property.key).map(\.value), set: set)
            case .person:
                TokenEditor(items: Self.items(of: property, as: .list), isTags: false,
                            suggestions: { typed, items in model.store.peopleSuggestions(for: typed, in: .init(property: property.key) ?? .people, excluding: items).map { "[[\(model.store.linkText(forPerson: $0))]]" } },
                            noteTitles: { model.store.peopleSuggestions(for: $0, in: .init(property: property.key) ?? .people) + model.titleSuggestions(for: $0) },
                            link: link, commit: { items in set(items.map { PropertyLink.linkedName($0) == nil ? "[[\($0)]]" : $0 }) })
            case .rating:
                RatingValue(value: property.values.first.flatMap { Double($0) }.map { Int($0.rounded()) } ?? 0, stars: kind.stars) { stars in
                    set(stars == 0 ? [] : [String(stars)])
                }
            case .note:
                TextValue(property: property, isNumber: false, link: link,
                          noteTitles: { model.store.noteSuggestions(inFolder: kind.folder, typed: $0) },
                          suggestions: { typed in model.store.noteSuggestions(inFolder: kind.folder, typed: typed).map { "[[\(model.store.linkText(forTitle: $0))]]" } },
                          set: set)
            }
        } else {
            switch type {
            case .list, .tags, .aliases:
                TokenEditor(items: Self.items(of: property, as: type), isTags: type == .tags,
                            suggestions: { typed, items in
                                type == .tags ? model.store.tagSuggestions(for: typed, excluding: items)
                                    : model.store.propertySuggestions(forKey: property.key, typed: typed, excluding: items)
                            },
                            noteTitles: noteTitles, link: link, commit: { set($0) })
            case .checkbox:
                Toggle("", isOn: Binding(
                    get: { property.values.first?.lowercased() == "true" },
                    set: { set([$0 ? "true" : "false"]) }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()
            case .date, .datetime:
                DateValue(property: property, hasTime: type == .datetime, set: set)
            case .text, .number:
                TextValue(property: property, isNumber: type == .number, link: link,
                          noteTitles: type == .number ? { _ in [] } : noteTitles,
                          suggestions: { typed in
                              type == .number ? [] : model.store.propertySuggestions(forKey: property.key, typed: typed, excluding: [typed])
                          }, set: set)
            }
        }
    }

    private func set(_ values: [String]) {
        session.setProperty(property.key, to: values, isList: type.isList, order: order)
    }

    /// Notes for a `[[link]]` being typed: those linked in this field in other notes first
    /// (people in `people`), then the rest.
    private func noteTitles(_ partial: String) -> [String] {
        let used = model.store.propertySuggestions(forKey: property.key, typed: partial)
            .filter { $0.hasPrefix("[[") && $0.hasSuffix("]]") }
            .map { String($0.dropFirst(2).dropLast(2)).components(separatedBy: "|")[0] }
        var seen = Set<String>()
        return (used + model.titleSuggestions(for: partial)).filter { seen.insert($0.lowercased()).inserted }
    }

    /// A value that is a wikilink (`[[Note]]`, `[[Note|label]]`) or a web address, shown as a
    /// link to follow.
    private func link(_ value: String) -> PropertyLink? {
        PropertyLink(value, from: session.note.id, resolver: model.store.linkResolver) { target in
            let pane = model.panes.first { $0.tab.noteID == session.note.id } ?? model.panes[model.activePane]
            model.open(.note(target), from: session.note.id, inPane: pane.id)
        }
    }
}

/// A property value that is a single wikilink, as Obsidian writes links in properties: shown
/// without its brackets, coloured as links are in the note (paler when there's no such note).
/// Or a web address (`https://…`), which opens in the browser.
struct PropertyLink {
    let target: String
    let label: String
    let exists: Bool
    let open: (String) -> Void
    /// Set for a web address, which opens there instead of as a note.
    var url: URL?

    init?(_ value: String, from sourceID: Note.ID, resolver: LinkResolver, open: @escaping (String) -> Void) {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let url = Self.webAddress(trimmed) {
            target = trimmed
            label = trimmed
            exists = true
            self.url = url
            self.open = { _ in NSWorkspace.shared.open(url) }
            return
        }
        guard trimmed.hasPrefix("[["), trimmed.hasSuffix("]]"), trimmed.count > 4 else { return nil }
        let inside = trimmed.dropFirst(2).dropLast(2)
        guard !inside.contains("[["), !inside.contains("]]") else { return nil }
        let parts = inside.split(separator: "|", maxSplits: 1).map(String.init)
        target = parts[0]
        label = parts.count > 1 ? parts[1] : parts[0]
        exists = resolver.resolve(wikiTarget: target, from: sourceID) != nil
        self.open = open
    }

    /// The note a value links to, if it's just one wikilink (`[[Sam Lee]]` gives "Sam Lee").
    static func linkedName(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[["), trimmed.hasSuffix("]]"), trimmed.count > 4 else { return nil }
        let inside = trimmed.dropFirst(2).dropLast(2)
        guard !inside.contains("[["), !inside.contains("]]") else { return nil }
        return inside.split(separator: "|", maxSplits: 1).first.map(String.init)
    }

    /// A whole value that's a web address: http or https, with somewhere to go, and no spaces.
    static func webAddress(_ value: String) -> URL? {
        guard !value.contains(where: \.isWhitespace), let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else { return nil }
        return url
    }

    @MainActor var text: some View {
        Text(label)
            .foregroundStyle(Color(nsColor: exists ? .linkColor : .linkColor.withAlphaComponent(0.5)))
            .lineLimit(1)
            .truncationMode(url == nil ? .tail : .middle)
            .onTapGesture { open(target) }
            .pointingHand()
            .help(url != nil ? "Open \(target)" : exists ? "Open “\(target)”" : "Create “\(target)”")
    }
}

/// A field's placeholder ("Empty"), drawn over it while it's empty: the field's own was
/// darker until clicked into, then the system's lighter grey, which looked like it moved.
struct PropertyPlaceholder: ViewModifier {
    let text: String
    let isShown: Bool

    func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            if isShown {
                Text(text)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// A `[[wikilink]]` being typed at the end of a field: where its `[[` starts, and the title
/// typed so far (none once it's closed with `]]` or has a `|` label).
func wikiLinkBeingTyped(in text: String) -> (start: String.Index, partial: String)? {
    guard let open = text.range(of: "[[", options: .backwards) else { return nil }
    let partial = text[open.upperBound...]
    guard !partial.contains("]") && !partial.contains("|") else { return nil }
    return (open.lowerBound, String(partial))
}

/// Suggestions under a field, as outlined capsules to click: tags from the vault, what's been
/// put in the field in other notes, or the titles of notes for a `[[link]]` being typed. A
/// link shows as the note's name, without its brackets.
private struct SuggestionChips: View {
    let suggestions: [String]
    /// The one Tab takes (macOS 14 and later), marked as it: the first, until ↑ or ↓ moves it.
    let highlighted: Int
    let pick: (String) -> Void

    private var tabTakesOne: Bool {
        if #available(macOS 14, *) { true } else { false }
    }

    var body: some View {
        PropertyFlow(spacing: 4) {
            ForEach(Array(suggestions.enumerated()), id: \.element) { index, suggestion in
                let isTabs = tabTakesOne && index == highlighted
                Button { pick(suggestion) } label: {
                    Text(suggestion.hasPrefix("[[") && suggestion.hasSuffix("]]") ? String(suggestion.dropFirst(2).dropLast(2)) : suggestion)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        // Tab's, in the accent colour; the rest outlined. The same size either
                        // way, so nothing moves as the first changes.
                        .background(ChipShape.tag.fill(Color.accentColor.opacity(isTabs ? 0.15 : 0)))
                        .overlay(ChipShape.tag.strokeBorder(isTabs ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.4)))
                        .foregroundStyle(isTabs ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(isTabs ? "Press Tab to use this" : "")
            }
        }
    }
}

/// Suggestions for a field, under it.
private struct FieldSuggestions: ViewModifier {
    let suggestions: [String]
    var highlighted: Int = 0
    let pick: (String) -> Void

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content
            // (Not there at all with none: its spacing made a row taller while it was edited.)
            if !suggestions.isEmpty { SuggestionChips(suggestions: suggestions, highlighted: highlighted, pick: pick) }
        }
    }
}

/// Which suggestion the keys take: the first, until ↑ or ↓ moves on from it. Return takes
/// one only once it's been moved to, so Return still saves what's typed, as it always has.
/// Escape puts the suggestions away until what's typed changes.
private struct SuggestionHighlight: Equatable {
    var index = 0
    var wasMoved = false
    var isDismissed = false

    /// What to show of `suggestions`: none once put away.
    func shown(_ suggestions: [String]) -> [String] { isDismissed ? [] : suggestions }

    /// One on (or back, for a negative step), stopping at either end.
    mutating func move(by step: Int, among count: Int) {
        guard count > 0 else { return }
        index = min(max(index + step, 0), count - 1)
        wasMoved = true
    }
}

/// While there are suggestions (macOS 14 and later): ↓ and ↑ move the highlight through them,
/// Tab takes the highlighted one (the first, unless moved), and so does Return once the
/// highlight has been moved; Escape puts them away. The highlight goes back to the first when
/// the suggestions change.
private struct SuggestionKeys: ViewModifier {
    let suggestions: [String]
    @Binding var highlight: SuggestionHighlight
    let pick: (String) -> Void

    private var highlighted: String? {
        let shown = highlight.shown(suggestions)
        return shown.indices.contains(highlight.index) ? shown[highlight.index] : shown.first
    }

    func body(content: Content) -> some View {
        if #available(macOS 14, *) {
            content
                .onKeyPress(.tab) {
                    guard let highlighted else { return .ignored }
                    pick(highlighted)
                    return .handled
                }
                .onKeyPress(.return) {
                    guard highlight.wasMoved, let highlighted else { return .ignored }
                    pick(highlighted)
                    return .handled
                }
                .onKeyPress(.downArrow) { move(by: 1) }
                .onKeyPress(.upArrow) { move(by: -1) }
                .onKeyPress(.escape) {
                    guard highlighted != nil else { return .ignored }
                    highlight.isDismissed = true
                    return .handled
                }
                .onChange(of: suggestions) { _ in if highlight != SuggestionHighlight() { highlight = SuggestionHighlight() } }
        } else {
            content
        }
    }

    @available(macOS 14, *)
    private func move(by step: Int) -> KeyPress.Result {
        guard highlighted != nil else { return .ignored }
        highlight.move(by: step, among: suggestions.count)
        return .handled
    }
}

/// For a value being edited in its row of the card, not in a pop-out: what to do when it's
/// finished with Return, and when the keyboard goes elsewhere.
struct RowEditing {
    var done: () -> Void
    var left: () -> Void
}

extension EnvironmentValues {
    @Entry var rowEditing: RowEditing?
}

/// Text, or a number, in a field: Return or clicking away saves it.
private struct TextValue: View {
    @EnvironmentObject private var model: VaultModel
    let property: Frontmatter.Property
    let isNumber: Bool
    let link: (String) -> PropertyLink?
    /// Note titles for a `[[link]]` being typed, best first.
    let noteTitles: (String) -> [String]
    /// What's been put in this field in other notes, for what's typed.
    let suggestions: (String) -> [String]
    let set: ([String]) -> Void
    @State private var text = ""
    @State private var isEditing = false
    @FocusState private var isFocused: Bool
    /// Worked out when what's typed changes, not each time the view is: it can mean going
    /// through every note's title.
    @State private var suggested: [String] = []
    @State private var highlight = SuggestionHighlight()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rowEditing) private var row

    private var displayed: String { property.values.joined(separator: ", ") }

    var body: some View {
        // A web address stays an ordinary field, to select and edit (in the link colour while
        // it isn't being edited), with the arrow notes put after web links, which opens it.
        // (In a row, it's here only to be edited: the row shows it otherwise.)
        if row != nil {
            field
        } else if let shownLink = link(displayed), let url = shownLink.url {
            let address = field.foregroundStyle(isFocused ? Color.primary : Color(nsColor: .linkColor))
            let open = Button { NSWorkspace.shared.open(url) } label: {
                Image(systemName: "arrow.up.right.circle")
                    .foregroundStyle(Color(nsColor: .linkColor))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("Open \(url.absoluteString)")
            // The arrow just after the address; at the row's end for one too long to fit.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    address.fixedSize()
                    open
                    Spacer(minLength: 0)
                }
                HStack(spacing: 4) {
                    address
                    open
                }
            }
        // A link to a note shows as one until clicked beside to edit it. The field isn't there
        // under it meanwhile: its text cursor won over the link's pointing hand.
        } else if !isEditing, !isFocused, let shownLink = link(displayed) {
            HStack(spacing: 0) {
                shownLink.text
                Spacer(minLength: 0)
                    .contentShape(Rectangle())
                    .onTapGesture { edit() }
            }
            .onAppear { text = displayed }
            .onChange(of: property) { _ in text = displayed }
        } else {
            field
        }
    }

    private func edit() {
        isEditing = true
        DispatchQueue.main.async { isFocused = true }
    }

    /// Notes whose titles fit a `[[link]]` being typed, otherwise what's been put in this
    /// field before that fits what's typed.
    private func suggest() {
        let new = fieldSuggestions
        if new != suggested { suggested = new }
    }

    private var fieldSuggestions: [String] {
        guard isFocused else { return [] }
        if let typing = wikiLinkBeingTyped(in: text) { return Array(noteTitles(typing.partial).prefix(8)) }
        return suggestions(text)
    }

    /// Finishes the `[[link]]` being typed with a note's title, or takes a value used before.
    private func pick(_ suggestion: String) {
        if let typing = wikiLinkBeingTyped(in: text) {
            text = String(text[..<typing.start]) + "[[" + model.store.linkText(forTitle: suggestion) + "]]"
        } else {
            text = suggestion
            commit()
        }
    }

    private var field: some View {
        plainField
            .modifier(SuggestionKeys(suggestions: suggested, highlight: $highlight, pick: pick))
            .modifier(FieldSuggestions(suggestions: highlight.shown(suggested), highlighted: highlight.index, pick: pick))
            .onChange(of: text) { _ in
                if highlight != SuggestionHighlight() { highlight = SuggestionHighlight() }
                suggest()
            }
            .onChange(of: isFocused) { _ in suggest() }
    }

    private var plainField: some View {
        // Wraps onto as many lines as it takes, rather than cutting a long value off. Return
        // still saves it.
        TextField("", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .modifier(PropertyPlaceholder(text: "Empty", isShown: text.isEmpty))
            .focused($isFocused)
            .onSubmit {
                commit()
                if let row { row.done() } else { dismiss() }
            }
            .onChange(of: isFocused) { focused in
                if !focused {
                    isEditing = false
                    commit()
                    row?.left()
                }
            }
            .onAppear {
                text = displayed
                DispatchQueue.main.async { isFocused = true }
            }
            .onDisappear { commit() }
            .onChange(of: property) { _ in
                if !isFocused { text = displayed }
            }
    }

    private func commit() {
        // A value is one line in the YAML: a line break typed (⌥↩) or pasted becomes a space.
        let value = text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard value != displayed else {
            if text != value { text = value }
            return
        }
        // A number must read as one; anything else goes back to what it was.
        if isNumber, !value.isEmpty, Double(value) == nil {
            NSSound.beep()
            text = displayed
            return
        }
        set(value.isEmpty ? [] : [value])
    }
}

/// A date, or a date and time, in the system's compact picker, with a button on hover that
/// sets it to today (or now). One written in a way Point doesn't read is shown as written,
/// with the same button. An empty one shows a button that sets it to today.
private struct DateValue: View {
    let property: Frontmatter.Property
    let hasTime: Bool
    let set: ([String]) -> Void
    @State private var isHovering = false

    private var value: PropertyDate.Value? { property.values.first.flatMap { PropertyDate.parse($0) } }

    var body: some View {
        if let value {
            HStack(spacing: 6) {
                DatePicker("", selection: Binding(
                    get: { value.date },
                    set: { set(formatted($0, like: value)) }
                ), displayedComponents: hasTime ? [.date, .hourAndMinute] : [.date])
                .labelsHidden()
                .datePickerStyle(.compact)
                .fixedSize()
                // Not for a date that's already today.
                setToToday(like: value, isShown: hasTime || !Calendar.current.isDateInToday(value.date))
            }
            .onHover { isHovering = $0 }
        } else if let text = property.values.first, !text.isEmpty {
            HStack(spacing: 6) {
                Text(text)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                setToToday(like: nil, isShown: true)
            }
            .onHover { isHovering = $0 }
        } else {
            Button("Empty") { set(formatted(Date(), like: nil)) }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help(hasTime ? "Set to now" : "Set to today")
        }
    }

    /// Shown on hover; always there, hidden, so the row doesn't move as it shows.
    private func setToToday(like value: PropertyDate.Value?, isShown: Bool) -> some View {
        let isVisible = isHovering && isShown
        return Button(hasTime ? "Set to now" : "Set to today") { set(formatted(Date(), like: value)) }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isShown)
    }

    /// `date`, written the way the property's date is (its separator, seconds and so on), or
    /// the usual way.
    private func formatted(_ date: Date, like value: PropertyDate.Value?) -> [String] {
        [PropertyDate.format(date, like: PropertyDate.Value(date: date, hasTime: hasTime, separator: value?.separator ?? "T", hasSeconds: value?.hasSeconds ?? false))]
    }
}

/// A list's items as tokens, each with a remove button, then a field to add more: Return or
/// a comma adds what's typed. Tags complete from the vault's tags.
private struct TokenEditor: View {
    @EnvironmentObject private var model: VaultModel
    let items: [String]
    let isTags: Bool
    let suggestions: (String, [String]) -> [String]
    /// Note titles for a `[[link]]` being typed as an item, best first.
    var noteTitles: (String) -> [String] = { _ in [] }
    var link: (String) -> PropertyLink? = { _ in nil }
    let commit: ([String]) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool
    /// Worked out when what's typed changes, not each time the view is: it can mean going
    /// through every note's title.
    @State private var matches: [String] = []
    @State private var highlight = SuggestionHighlight()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rowEditing) private var row

    var body: some View {
        // The field fills the rest of its line, so a click anywhere beside the tokens goes
        // into it, not only one on what's typed (it was no wider than that).
        PropertyFlow(spacing: 4, fillsLast: true) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                PillToken(text: item, isTag: isTags, link: isTags ? nil : link(item)) {
                    commit(items.enumerated().filter { $0.offset != index }.map(\.element))
                }
            }
            field
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Matching tags from the vault while typing one, or notes while typing a link.
        .modifier(FieldSuggestions(suggestions: highlight.shown(matches), highlighted: highlight.index, pick: pick))
    }

    private func match() {
        let new = suggestedMatches
        if new != matches { matches = new }
    }

    /// What to suggest for what's typed: notes for a `[[link]]`, otherwise tags (for tags).
    private var suggestedMatches: [String] {
        guard isFocused else { return [] }
        if !isTags, let typing = wikiLinkBeingTyped(in: draft) {
            return Array(noteTitles(typing.partial).prefix(8))
        }
        return suggestions(draft, items)
    }

    /// Adds a suggestion as an item: a note as a link to it.
    private func pick(_ suggestion: String) {
        let isLink = !isTags && wikiLinkBeingTyped(in: draft) != nil
        draft = ""
        commit(items + [isLink ? "[[" + model.store.linkText(forTitle: suggestion) + "]]" : suggestion])
    }

    @ViewBuilder private var field: some View {
        let base = TextField("", text: $draft)
            .textFieldStyle(.plain)
            .modifier(PropertyPlaceholder(text: items.isEmpty ? "Empty" : "Add…", isShown: draft.isEmpty))
            .modifier(SuggestionKeys(suggestions: matches, highlight: $highlight, pick: pick))
            .frame(minWidth: 60, maxWidth: .infinity)
            // As tall as a token, focused or not, typed in or not, so the row's height never
            // changes while an item is added (it went shorter while typing, then back).
            .frame(height: TagChip.height)
            .focused($isFocused)
            // In a chip's popover: ready to type in, Return with nothing typed is done, and
            // closing it keeps what was typed.
            .onAppear { DispatchQueue.main.async { isFocused = true } }
            .onDisappear { add() }
            .onSubmit {
                if !draft.trimmingCharacters(in: .whitespaces).isEmpty { add() } else if let row { row.done() } else { dismiss() }
            }
            .onChange(of: draft) { text in
                if highlight != SuggestionHighlight() { highlight = SuggestionHighlight() }
                if text.contains(",") { add() }
                match()
            }
            .onChange(of: isFocused) { focused in
                if !focused { add() }
                match()
                if !focused { row?.left() }
            }
            .onChange(of: items) { _ in match() }
        if #available(macOS 14, *) {
            // ⌫ with the cursor at the start of the field (or in an empty one) removes the item
            // just before it, the last, as its remove button does. Anywhere else it deletes text.
            // (Mac's ⌫ sends DEL, not the backspace SwiftUI's `.delete` is, so it's matched by
            // what it types: `.delete` alone never saw it.)
            base.onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}")]) { _ in
                guard !items.isEmpty, draft.isEmpty || cursorIsAtStart() else { return .ignored }
                commit(Array(items.dropLast()))
                return .handled
            }
        } else {
            base
        }
    }

    /// Whether the focused field's cursor is at the start of its text, with nothing selected.
    /// (SwiftUI's field doesn't say where its cursor is before macOS 15; its editor does.)
    private func cursorIsAtStart() -> Bool {
        guard let editor = (NSApp.keyWindow ?? model.window)?.firstResponder as? NSTextView else { return false }
        return editor.selectedRange() == NSRange(location: 0, length: 0)
    }

    /// Adds what's typed (several, if commas separate them), skipping any already there.
    private func add() {
        let typed = draft.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            // (Tags have no spaces: "service design" is service-design.)
            .map { isTags ? TopicTree.cleaned($0) : $0 }
            .filter { !$0.isEmpty }
        draft = ""
        let new = typed.filter { item in !items.contains { $0.caseInsensitiveCompare(item) == .orderedSame } }
        guard !new.isEmpty else { return }
        commit(items + new)
    }
}

/// Lays its views out in rows, left to right, wrapping when a row is full.
struct PropertyFlow: Layout {
    var spacing: CGFloat = 4
    /// The last view takes the rest of its row.
    var fillsLast = false
    /// Between rows, if not as between views.
    var lineSpacing: CGFloat?
    /// Views kept together: if they don't all fit in what's left of a row, they start the next.
    /// The view before them is what parts them from the rest, put out of sight if they do.
    var together: Range<Int>?
    /// Something wider than the whole flow is measured again at its width, for its text to wrap.
    var wrapsWide = false

    /// Each view's size, measured once a layout pass rather than in each step of it (a text
    /// field is slow to measure, and the strip is laid out anew for each note opened).
    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func updateCache(_ cache: inout [CGSize], subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        wrap(&cache, subviews, in: proposal.width)
        let rows = arrange(cache, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + (lineSpacing ?? spacing) * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        wrap(&cache, subviews, in: bounds.width)
        var y = bounds.minY
        for row in arrange(cache, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                var size = cache[index]
                if fillsLast, index == subviews.count - 1 { size.width = max(size.width, bounds.maxX - x) }
                if let together, index == together.lowerBound - 1, !row.indices.contains(together.lowerBound) {
                    subviews[index].place(at: CGPoint(x: -10_000, y: y), proposal: ProposedViewSize(size))
                    continue
                }
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += cache[index].width + spacing
            }
            y += row.height + (lineSpacing ?? spacing)
        }
    }

    /// (Of those already wrapped, too: the width may have changed.)
    private func wrap(_ cache: inout [CGSize], _ subviews: Subviews, in width: CGFloat?) {
        guard wrapsWide, let width, width > 0, width < .infinity else { return }
        for index in subviews.indices {
            let whole = subviews[index].sizeThatFits(.unspecified)
            cache[index] = whole.width > width ? subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) : whole
        }
    }

    /// The first row's baseline, so the property's name beside it lines up with the text in
    /// it. Every item is a line of the strip's text centred in its row, so it's where that
    /// line's baseline falls. (Without it, SwiftUI took the layout's bottom edge for its
    /// baseline, and the name sat high beside tokens; nor can the items' own be trusted: a
    /// link token's comes from its remove button, and a text field's is below its text.)
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout [CGSize]) -> CGFloat? {
        guard guide == .firstTextBaseline, let row = arrange(cache, width: bounds.width).first else { return nil }
        return bounds.minY + row.height / 2 + (Self.font.ascender + Self.font.descender) / 2
    }

    nonisolated(unsafe) private static let font = NSFont.preferredFont(forTextStyle: .body)

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ sizes: [CGSize], width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, size) in sizes.enumerated() {
            var needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if let together, index == together.lowerBound, together.upperBound <= sizes.count {
                needed += sizes[together].dropFirst().reduce(0) { $0 + spacing + $1.width }
            }
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

extension View {
    /// The pointing hand over something clickable that isn't a button.
    @ViewBuilder func pointingHand() -> some View {
        if #available(macOS 15, *) {
            pointerStyle(.link)
        } else {
            onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        }
    }
}


/// A choice property's value: a menu of its choices, and None.
private struct ChoiceValue: View {
    let value: String
    let choices: [String]
    let set: ([String]) -> Void

    var body: some View {
        Menu {
            ForEach(choices, id: \.self) { choice in
                Button { set([choice]) } label: {
                    if choice.lowercased() == value.lowercased() { Label(choice, systemImage: "checkmark") } else { Text(choice) }
                }
            }
            if !choices.isEmpty { Divider() }
            Button("None") { set([]) }
        } label: {
            Text(value.isEmpty ? "Choose" : value)
                .foregroundStyle(value.isEmpty ? .tertiary : .primary)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(choices.contains { $0.lowercased() == value.lowercased() } || value.isEmpty ? "Choose" : "Not one of the choices")
    }
}

/// A rating: stars to click. Clicking the rating it has clears it.
struct RatingValue: View {
    let value: Int
    let stars: Int
    let set: (Int) -> Void
    @State private var hovered: Int?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...stars, id: \.self) { star in
                Image(systemName: star <= (hovered ?? value) ? "star.fill" : "star")
                    .foregroundStyle(star <= (hovered ?? value) ? Color.accentColor : Color.secondary.opacity(0.6))
                    .contentShape(Rectangle())
                    .onTapGesture { set(star == value ? 0 : star) }
                    .onHover { inside in if inside { hovered = star } else if hovered == star { hovered = nil } }
                    .accessibilityLabel("\(star) of \(stars)")
            }
        }
        .help(value == 0 ? "No rating" : "\(value) of \(stars)")
    }
}

/// The choices a choice property offers, one per line.
struct ChoicesSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let key: String
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choices for \(key)")
                .font(.headline)
            TextEditor(text: $text)
                .font(.body)
                .frame(width: 280, height: 160)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            Text("One per line, in the order they’re offered.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    var seen = Set<String>()
                    let choices = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
                    model.store.setPointType(PointTypes.Definition(type: .choice, choices: choices), forKey: key)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .onAppear {
            text = (model.store.pointTypes.definition(forKey: key)?.choices ?? []).joined(separator: "\n")
        }
    }
}
