import IndexKit
import SwiftUI
import VaultKit

/// A note's properties under its title: a line of facts (who, when, where it's from), then its
/// tags, on the blue they have in the text. ⋯ opens what they leave out (`OtherProperties`). Point at a
/// fact and it lights up; click it to edit it in a popover. A tag opens its page. What a
/// template left empty is asked for faintly ("+ people"); anything else is under +, which shows
/// with ⋯ while the header's pointed at. Tab from the title comes here: Tab and the arrows move
/// along, Return opens one, and Tab past the end goes to the text.
/// A note with no tags is offered one or two (see `TopicSuggester`), dashed with a sparkle:
/// a click adds one. One with nobody in `people` is offered whoever its title names, the same way
/// (see `PeopleSuggester`). A note with no properties has the row too, to give it some.
struct PropertyChipsRow: View {
    @EnvironmentObject private var model: VaultModel
    let frontmatter: Frontmatter
    @ObservedObject var session: EditorSession
    let entries: Int
    /// A note with nothing to show: it's asked for its type, and there's nothing left out.
    var isBare = false
    /// Whether the pop-out of what's left out is open.
    var showsRest: Binding<Bool> = .constant(false)

    /// What's being edited, by its ID.
    @State private var editing: String?
    /// What the keyboard is on.
    @State private var focused: String?
    @State private var isPointedAt = false
    /// The choice property whose choices are being edited, while that sheet shows.
    @State private var editingChoices: String?
    @StateObject private var topics = TopicSuggester()
    @StateObject private var people = PeopleSuggester()

    private static let addID = "+"

    /// What the tags are worked out from anew: another note, its text arriving, or a new title.
    private struct TopicsKey: Hashable {
        let note: Note.ID, title: String, isLoaded: Bool
    }

    var body: some View {
        let expected = model.store.expectedProperties(of: frontmatter), typeKey = model.store.kinds.property
        let shown = PropertyChips(frontmatter, title: session.note.title, order: expected.order, prompts: expected.prompts,
                                  typeKey: typeKey, asks: isBare ? [typeKey] : [])
        let tags = shown.tags.flatMap(\.property).map { PropertyValue.items(of: $0, as: .tags) } ?? []
        let offered = topics.offered(having: TopicSuggester.topics(in: frontmatter))
        let named = people.offered(having: PeopleSuggester.people(in: frontmatter))
        let showsTags = shown.tags != nil || !offered.isEmpty || editing == PropertyChips.tagsKey
        // (The description is under the title already.)
        let description = PropertyChips.description(in: frontmatter)?.id, rest = shown.rest.filter { $0.id != description }
        let ids = shown.facts.map(\.id) + named.map(Self.id(ofPerson:)) + (showsTags ? [PropertyChips.tagsKey] : []) + offered.map(Self.id) + [Self.addID]
        VStack(alignment: .leading, spacing: LightLook.now.headerGap ?? 10) {
            // On one line, the tags follow the facts, in the same flow.
            let isOneLine = LightLook.now.isPropertiesOneLine
            if !shown.facts.isEmpty || !named.isEmpty || !showsTags || isOneLine {
                // (As words, tags stay together: on the facts' line if they all fit, else on the next.)
                let before = shown.facts.count + named.count + 1
                PropertyFlow(spacing: 0, lineSpacing: LightLook.now.headerGap, together: isOneLine && before > 1 && !tags.isEmpty ? before..<before + tags.count : nil) {
                    ForEach(Array(shown.facts.enumerated()), id: \.element.id) { index, chip in
                        // (What's between two stays with the first, so no line starts with it.)
                        HStack(spacing: 0) {
                            fact(chip, order: expected.order)
                            if index + 1 < shown.facts.count { Text("·").foregroundStyle(.tertiary).padding(.horizontal, 6).accessibilityHidden(true) }
                        }
                    }
                    ForEach(named, id: \.self) { person($0, order: expected.order).padding(.leading, $0 == named.first && shown.facts.isEmpty ? 0 : 6) }
                    if showsTags, isOneLine {
                        if before > 1, !tags.isEmpty { Text("·").foregroundStyle(.tertiary).padding(.horizontal, 6).accessibilityHidden(true) }
                        ForEach(tags, id: \.self) { tag in
                            tagChip(tag, among: tags).padding(.trailing, LightLook.now.tags == .word ? 9 : 5)
                        }
                        tagsPrompt(shown, tags: tags).padding(.leading, shown.facts.isEmpty ? 0 : 8)
                        ForEach(offered) { suggestion($0, order: expected.order).padding(.leading, 4) }
                    }
                    if !showsTags || isOneLine { tools(shown, rest: rest, order: expected.order) }
                }
                .popover(isPresented: isOneLine ? isEditing(PropertyChips.tagsKey) : .constant(false), attachmentAnchor: .rect(.rect(CGRect(x: 0, y: 0, width: 120, height: TagChip.height))), arrowEdge: .bottom) {
                    editor(of: shown.tags ?? .init(key: PropertyChips.tagsKey, property: nil, isPrompt: true), order: expected.order)
                }
            }
            if showsTags, !isOneLine {
                PropertyFlow(spacing: LightLook.now.headerGap ?? 5) {
                    ForEach(tags, id: \.self) { tagChip($0, among: tags) }
                    tagsPrompt(shown, tags: tags)
                    ForEach(offered) { suggestion($0, order: expected.order) }
                    tools(shown, rest: rest, order: expected.order)
                }
                .popover(isPresented: isEditing(PropertyChips.tagsKey), attachmentAnchor: .rect(.rect(CGRect(x: 0, y: 0, width: 120, height: TagChip.height))), arrowEdge: .bottom) {
                    editor(of: shown.tags ?? .init(key: PropertyChips.tagsKey, property: nil, isPrompt: true), order: expected.order)
                }
            }
        }
        .font(.system(size: NSFont.systemFontSize))
        // Tags straight under the title: a pill fills its line, so it needs the room a fact's
        // words have around them. Then the title, facts, tags and what's below are evenly apart.
        .padding(.top, shown.facts.isEmpty && (showsTags || !named.isEmpty) ? LightLook.now.headerGap.map { _ in 2 } ?? 6 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { isPointedAt = $0 }
        // The keyboard's here, not in the note's text, while something here has it.
        .background {
            if focused != nil {
                ChipKeys(press: { key in press(key, among: ids, offered: offered, named: named, order: expected.order) }, leave: { if editing == nil { focused = nil } })
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugChip"))) { note in
            switch note.object as? String {
            case "suggested": if let first = offered.first { TopicSuggester.add(first, to: session, order: expected.order) }
            case "person": if let first = named.first { PeopleSuggester.add(first, to: session, store: model.store, order: expected.order) }
            case "point": isPointedAt = true
            case let id: editing = id
            }
        }
        #endif
        .task(id: TopicsKey(note: session.note.id, title: session.note.title, isLoaded: session.isLoaded)) {
            async let tags: Void = topics.work(out: session, store: model.store)
            async let names: Void = people.work(out: session, store: model.store)
            _ = await (tags, names)
        }
        .onChange(of: entries) { _, _ in focused = ids.first }
        // A link in a property, just followed here from another note: one that's left out is shown.
        .onChange(of: session.revealedProperty) { _, key in
            if let key, rest.contains(where: { $0.key == key }) { showsRest.wrappedValue = true }
        }
        .sheet(isPresented: Binding(get: { editingChoices != nil }, set: { if !$0 { editingChoices = nil } })) {
            if let key = editingChoices { ChoicesSheet(key: key) }
        }
    }

    private func isEditing(_ id: String) -> Binding<Bool> {
        Binding(get: { editing == id }, set: { if !$0, editing == id { editing = nil } })
    }

    private func editor(of chip: PropertyChips.Chip, order: [String]) -> some View {
        ChipEditor(chip: chip, session: session, order: order, topics: topics).environmentObject(model)
    }

    private func fact(_ chip: PropertyChips.Chip, order: [String]) -> some View {
        FactView(look: look(of: chip), isFocused: focused == chip.id, isOpen: editing == chip.id,
                 isRevealed: chip.property != nil && session.revealedProperty == chip.key) { editing = chip.id }
            .popover(isPresented: isEditing(chip.id), arrowEdge: .bottom) { editor(of: chip, order: order) }
            .contextMenu { menu(for: chip) }
    }

    // MARK: Tags

    private func tagChip(_ tag: String, among tags: [String]) -> some View {
        let page = model.pageID(ofTag: tag)
        return TagChip(tag: tag, isFocused: focused == PropertyChips.tagsKey && tag == tags.first,
                       remove: { set(tags: tags.filter { $0 != tag }) }) { model.openFromPage(page, inPane: pane) }
            .contextMenu {
                Button("Open “\(tag)”") { model.open(page, inPane: pane, as: .here) }
                Button("Open in New Tab") { model.newTab(noteID: page) }
                Button("Open to the Side") { model.openToTheSide(page) }
                Divider()
                Button("Edit Tags") { editing = PropertyChips.tagsKey }
                Button("Remove from This Note") { set(tags: tags.filter { $0 != tag }) }
            }
    }

    /// Asks for tags, where a template left them empty.
    @ViewBuilder private func tagsPrompt(_ shown: PropertyChips, tags: [String]) -> some View {
        if tags.isEmpty, shown.tags != nil {
            FactView(look: .init(text: "tags", help: "Add tags", isPrompt: true), isFocused: focused == PropertyChips.tagsKey, isOpen: editing == PropertyChips.tagsKey) { editing = PropertyChips.tagsKey }
        }
    }

    private func set(tags: [String]) {
        let key = frontmatter.properties.first { $0.key.lowercased() == PropertyChips.tagsKey }?.key ?? PropertyChips.tagsKey
        session.setProperty(key, to: tags, isList: true)
    }

    private var pane: VaultModel.NotePane.ID { (model.panes.first { $0.tab.noteID == session.note.id } ?? model.panes[model.activePane]).id }

    private static func id(of suggestion: TopicSuggestion) -> String { "tag: " + suggestion.id }

    private func suggestion(_ suggestion: TopicSuggestion, order: [String]) -> some View {
        TagChip(tag: suggestion.name, isSuggestion: true, help: suggestion.why, isFocused: focused == Self.id(of: suggestion)) {
            TopicSuggester.add(suggestion, to: session, order: order)
        }
        .contextMenu {
            Button("Add to Tags") { TopicSuggester.add(suggestion, to: session, order: order) }
            Button("Don’t Suggest for This Note") { topics.turnDown(suggestion, for: session.note.id, store: model.store) }
        }
    }

    private static func id(ofPerson name: String) -> String { "person: " + name }

    private func person(_ name: String, order: [String]) -> some View {
        TagChip(tag: name, isSuggestion: true, help: "Add \(name) to this note’s people: the title names them", isFocused: focused == Self.id(ofPerson: name)) {
            PeopleSuggester.add(name, to: session, store: model.store, order: order)
        }
        .contextMenu {
            Button("Add to People") { PeopleSuggester.add(name, to: session, store: model.store, order: order) }
            Button("Don’t Suggest for This Note") { people.turnDown(name, for: session.note.id, store: model.store) }
        }
    }

    // MARK: Adding, and what's left out

    /// + and ⋯, last, while the header's pointed at. (Their room is always kept.)
    private func tools(_ shown: PropertyChips, rest: [Frontmatter.Property], order: [String]) -> some View {
        let isShown = isPointedAt || editing != nil || showsRest.wrappedValue || focused == Self.addID
        let adding = shown.missing.filter { $0.lowercased() != PropertyChips.tagsKey }
        // One the note lacks, being given a value.
        let new = editing.flatMap { id in adding.first { $0.lowercased() == id } }
        return HStack(spacing: 0) {
            Menu {
                Button("Tags") { editing = PropertyChips.tagsKey }
                ForEach(adding, id: \.self) { key in Button(Self.said(key)) { editing = key.lowercased() } }
                Divider()
                Button("Other Property…", action: add)
            } label: { Self.symbol("plus") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .overlay { if focused == Self.addID { ChipShape.tag.strokeBorder(Color.accentColor, lineWidth: 2) } }
                .help("Add tags or a property")
                .accessibilityLabel("Add tags or a property")
                .popover(isPresented: Binding(get: { new != nil }, set: { if !$0 { editing = nil } }), arrowEdge: .bottom) {
                    if let new { editor(of: .init(key: new, property: nil, isPrompt: true), order: order) }
                }
            if !rest.isEmpty, !isBare {
                Button { showsRest.wrappedValue.toggle() } label: { Self.symbol("ellipsis") }
                    .buttonStyle(.plain)
                    .help("Show other properties")
                    .accessibilityLabel("Show other properties")
            }
        }
        .popover(isPresented: showsRest, arrowEdge: .bottom) {
            OtherProperties(properties: rest, session: session, order: order, topics: topics,
                            look: { look(of: .init(key: $0.key, property: $0, isPrompt: PropertyChips.isEmpty($0))) },
                            menu: { AnyView(menu(for: .init(key: $0.key, property: $0, isPrompt: false), isLeftOut: true)) })
                .environmentObject(model)
        }
        .opacity(isShown ? 1 : 0)
        .padding(.leading, 4)
    }

    private static func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            // (No taller than a line of words, so it doesn't push one down.)
            .frame(width: 22, height: LightLook.now.headerGap == nil ? TagChip.height : LightLook.headerLine)
            .contentShape(Rectangle())
    }

    /// A property's name in a sentence: `date read` as "Date read".
    static func said(_ key: String) -> String { key.prefix(1).uppercased() + key.dropFirst() }

    private func press(_ key: ChipKeys.Key, among ids: [String], offered: [TopicSuggestion], named: [String], order: [String]) {
        guard let focused, let index = ids.firstIndex(of: focused) else { return self.focused = nil }
        switch key {
        case .next where index + 1 < ids.count: self.focused = ids[index + 1]
        case .next, .text:
            self.focused = nil
            session.focusText()
        case .right: self.focused = ids[min(index + 1, ids.count - 1)]
        case .left: self.focused = ids[max(index - 1, 0)]
        case .open:
            if focused == Self.addID {
                add()
            } else if let taken = offered.first(where: { Self.id(of: $0) == focused }) {
                // On to the next place, as this one goes.
                self.focused = index + 1 < ids.count ? ids[index + 1] : Self.addID
                TopicSuggester.add(taken, to: session, order: order)
            } else if let name = named.first(where: { Self.id(ofPerson: $0) == focused }) {
                self.focused = index + 1 < ids.count ? ids[index + 1] : Self.addID
                PeopleSuggester.add(name, to: session, store: model.store, order: order)
            } else {
                editing = focused
            }
        }
    }

    private func add() { NotificationCenter.default.post(name: .pointAddProperty, object: model) }

    @ViewBuilder private func menu(for chip: PropertyChips.Chip, isLeftOut: Bool = false) -> some View {
        if let property = chip.property, !chip.isPrompt {
            ForEach(links(of: property), id: \.target) { link in
                Button(link.url == nil ? "Open “\(link.label)”" : "Open Link") { link.open(link.target) }
            }
            if !isLeftOut { Button("Edit") { editing = chip.id } }
            Menu("Change Type") { PropertyTypePicker(property: property, session: session, model: model) }
            if model.store.pointTypes.definition(forKey: property.key)?.type == .choice {
                Button("Edit Choices…") {
                    showsRest.wrappedValue = false
                    editingChoices = property.key
                }
            }
            Divider()
            Button("Clear") { session.setProperty(property.key, to: [], isList: property.isList) }
            Button("Delete Property", role: .destructive) { session.removeProperty(property.key) }
        }
    }

    private func links(of property: Frontmatter.Property) -> [PropertyLink] {
        property.values.prefix(12).compactMap { value in
            PropertyLink(value, from: session.note.id, resolver: model.store.linkResolver) { target in
                model.open(.note(target), from: session.note.id, inPane: pane)
            }
        }
    }

    // MARK: How each looks

    private func look(of chip: PropertyChips.Chip) -> FactView.Look {
        let key = chip.key, lowered = key.lowercased()
        guard let property = chip.property, !chip.isPrompt else {
            return .init(text: lowered, help: "Add \(lowered)", isPrompt: true)
        }
        let type = model.store.propertyTypes.type(of: property)
        let kind = model.store.pointTypes.definition(forKey: key)
        let values = PropertyValue.items(of: property, as: type)
        let shown = values.map(NoteKinds.shownValue).filter { !$0.isEmpty }
        // People by first name and initial; the help has their full names.
        let isPeople = lowered == "people" || (kind?.type == .person && !["author", "authors"].contains(lowered))
        let names = isPeople ? shown.map(model.store.shortNames.shown) : shown
        let most = isPeople ? 5 : 3
        let few = names.prefix(most).joined(separator: ", ") + (shown.count > most ? " +\(shown.count - most)" : "")
        var look = FactView.Look(text: few, help: "\(Self.said(key)): \(shown.joined(separator: ", "))")
        if lowered == "status" {
            look.dot = Self.statusColour(values.first ?? "")
        } else if isPeople {
            look.name = "with"
            look.isAccented = LightLook.now.colorsProperties
        } else if kind?.type == .rating {
            look.text = String(repeating: "★", count: max(0, min(Int(Double(values.first ?? "") ?? 0), 10)))
        } else if type == .checkbox {
            look.symbol = values.first?.lowercased() == "true" ? "checkmark.square" : "square"
            look.text = Self.said(key)
        } else if type == .date || type == .datetime {
            look.text = Self.day(values.first ?? "", isTheNotes: lowered == "date", alwaysHasYear: lowered == "published")
            if !["date", "published"].contains(lowered) { look.name = Self.said(key) }
        } else if let url = PropertyLink.webAddress(values.first ?? "") {
            look.text = (url.host ?? "").replacingOccurrences(of: "www.", with: "")
        } else if kind == nil, !type.isList, !["author", "format", "category", "source"].contains(lowered) {
            look.name = Self.said(key)
        }
        // Something shows whatever it holds (a "false" that isn't a tick box, say).
        if look.text.isEmpty { look.text = values.first ?? key }
        return look
    }

    private static func statusColour(_ status: String) -> Color {
        switch status.lowercased() {
        case "draft", "in progress": .orange
        case "published", "done", "complete", "completed": .green
        case "idea": .purple
        default: .secondary
        }
    }

    /// "18 December", with the year if it isn't this one; the note's own day has its weekday
    /// too, this year. As written if it isn't a date.
    private static func day(_ text: String, isTheNotes: Bool, alwaysHasYear: Bool) -> String {
        guard let value = PropertyDate.parse(text) else { return text }
        let style = Date.FormatStyle.dateTime.day().month(.wide)
        guard !alwaysHasYear, Calendar.current.isDate(value.date, equalTo: Date(), toGranularity: .year) else { return value.date.formatted(style.year()) }
        // (Put together, as the system's own has a comma after the weekday in some places.)
        return (isTheNotes ? value.date.formatted(.dateTime.weekday(.wide)) + " " : "") + value.date.formatted(style)
    }
}

/// One of a note's facts, in grey, lit while it's pointed at; or a prompt for one.
struct FactView: View {
    struct Look: Equatable {
        /// Before the value, where the value alone wouldn't say what it is ("Read 10 December").
        var name: String?
        var symbol: String?
        var dot: Color?
        var text: String
        var isAccented = false
        var help: String
        var isPrompt = false
    }

    private static let widest: CGFloat = 340

    let look: Look
    let isFocused: Bool
    let isOpen: Bool
    /// Highlighted, as a place in the text is, when a link in it was just followed here.
    var isRevealed = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if look.isPrompt { Image(systemName: "plus").font(.system(size: 8, weight: .bold)) }
                if let dot = look.dot { Circle().fill(dot).frame(width: 7, height: 7) }
                if let symbol = look.symbol { Image(systemName: symbol).font(.system(size: 11)) }
                if let name = look.name { Text(name) }
                Text(look.text).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(look.isAccented ? AnyShapeStyle(Color.accentColor) : look.isPrompt ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
            }
            .foregroundStyle(look.isPrompt ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
            .frame(height: 20)
            .frame(maxWidth: Self.widest, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            // Lit a little past its edges, so the line's spacing is the words'.
            .background {
                RoundedRectangle(cornerRadius: chipCorner(5), style: .continuous)
                    .fill(Color.primary.opacity(isHovering || isOpen ? 0.07 : 0))
                    .overlay { RoundedRectangle(cornerRadius: chipCorner(5), style: .continuous).fill(Color(nsColor: .findHighlightColor).opacity(isRevealed ? 0.8 : 0)) }
                    .animation(.easeOut(duration: isRevealed ? 0.1 : 0.6), value: isRevealed)
                    .overlay { if isFocused { RoundedRectangle(cornerRadius: chipCorner(5), style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
                    .padding(.horizontal, -4)
                    .padding(.vertical, -1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(look.help)
        .accessibilityLabel(look.help)
    }
}

/// A tag's icon and name, as its pill has them. (Only a tag written in a note's text has a hash.)
struct TagLabel: View {
    @ObservedObject private var lightness = Lightness.shared
    let name: String

    var body: some View {
        HStack(spacing: 4) {
            if lightness.look.tags == .pill {
                Image(systemName: "tag").font(.system(size: 10)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Text(name).lineLimit(1).truncationMode(.tail)
        }
    }
}

/// A pill's ×, the same on every one that can be taken off (tags, people, a list's items), as a
/// tab's is: shown on hover, over the end of the name, which fades out before it (`PillFade`),
/// so the pill stays the size it was and none after it move.
struct PillRemove: ViewModifier {
    static let size: CGFloat = 16
    static var trailing: CGFloat { (TagChip.height - size) / 2 }

    let help: String
    /// While the pill's pointed at.
    let isShown: Bool
    var isBlue = true
    let remove: (() -> Void)?
    /// Whether the pointer is on the ×.
    @State private var isOver = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .trailing) {
                if let remove, LightLook.now.isOneShape {
                    ChipRemove(help: help, isBlue: isBlue, action: remove)
                        .opacity(isShown || ChipRemove.showsHovers ? 1 : 0)
                        .allowsHitTesting(isShown)
                        .accessibilityHidden(true) // It's an action of the pill's, below.
                } else if let remove {
                    Button(action: remove) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(isOver ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .frame(width: Self.size, height: Self.size)
                            .background(Circle().fill(TopBar.hoverColor).opacity(isOver ? 1 : 0))
                            .padding(.trailing, Self.trailing)
                            .frame(height: TagChip.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isOver = $0 }
                    .help(help)
                    .opacity(isShown ? 1 : 0)
                    .allowsHitTesting(isShown)
                    .accessibilityHidden(true) // It's an action of the pill's, below.
                }
            }
            .animation(.easeOut(duration: 0.1), value: isOver)
            .accessibilityActions { if let remove { Button(help, action: remove) } }
    }
}

/// A pill's name, faded out before its × (see `PillRemove`).
struct PillFade: ViewModifier {
    let isFaded: Bool
    private static let width: CGFloat = 10

    func body(content: Content) -> some View {
        let room = PillRemove.size + PillRemove.trailing
        content.mask {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.width)
                Color.clear.frame(width: room)
            }
            .padding(.trailing, isFaded ? 0 : -(Self.width + room))
        }
    }
}

/// One item of a list being edited: a pill with a ×, a tag's as in the header and others grey.
struct PillToken: View {
    let text: String
    let isTag: Bool
    var link: PropertyLink?
    let remove: () -> Void
    @State private var isHovering = false

    var body: some View {
        Group {
            if let link { link.text } else if isTag { TagLabel(name: text) } else { Text(text).lineLimit(1) }
        }
        .raisedInChip()
        .foregroundStyle(isTag && LightLook.now.isOneShape ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
        .padding(.leading, isTag ? TagChip.iconInset : TagChip.textInset)
        .padding(.trailing, TagChip.textInset)
        .frame(height: TagChip.height)
        .modifier(PillFade(isFaded: isHovering))
        .background { if isTag, LightLook.now.tags != .pill { ChipFace(isLit: isHovering) } else { ChipShape.tag.fill(isTag ? TagChip.fill : Color.primary.opacity(0.07)) } }
        .modifier(PillRemove(help: "Remove “\(link?.label ?? text)”", isShown: isHovering, isBlue: isTag, remove: remove))
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

/// A field in a pop-out, as the list's filters have: filled, with no outline or focus ring, as
/// the cursor in it is enough. A magnifying glass says it finds something.
struct PopoutField: ViewModifier {
    var finds = false

    func body(content: Content) -> some View {
        HStack(spacing: 6) {
            if finds {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            content.textFieldStyle(.plain)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 28)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: menuCorner(8), style: .continuous))
    }
}

/// A month to pick a day from: the system's, with no focus ring (SwiftUI's own draws one round
/// the month as a pop-out opens, square to its corners). The arrow keys still move the day.
struct MonthPicker: NSViewRepresentable {
    @Binding var date: Date

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.isBezeled = false
        picker.isBordered = false
        picker.drawsBackground = false
        picker.focusRingType = .none
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.changed(_:))
        picker.dateValue = date
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.date = $date
        if picker.dateValue != date { picker.dateValue = date }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSDatePicker, context: Context) -> CGSize? { nsView.fittingSize }

    func makeCoordinator() -> Coordinator { Coordinator(date: $date) }

    @MainActor final class Coordinator: NSObject {
        var date: Binding<Date>
        init(date: Binding<Date>) { self.date = date }
        @objc func changed(_ picker: NSDatePicker) { date.wrappedValue = picker.dateValue }
    }
}

/// A tag, on the pale blue one has in a note's text (see `PointLayoutManager`), with a tag icon.
/// Or one suggested: dashed, with a sparkle.
struct TagChip: View {
    static let height = LightLook.chipHeight
    /// From a pill's ends to an icon, and to words: words need more, to look as far from a
    /// round end as a small icon does. (A chip has no icon, and its ends aren't round.)
    static var iconInset: CGFloat { LightLook.now.tags == .pill ? 9 : 8 }
    static var textInset: CGFloat { LightLook.now.tags == .pill ? 12 : 8 }
    static let fill = Color(nsColor: NSColor(name: nil) { appearance in
        var fill = NSColor.selectedTextBackgroundColor
        appearance.performAsCurrentDrawingAppearance {
            fill = NSColor.selectedTextBackgroundColor.blended(withFraction: 0.25, of: .textBackgroundColor) ?? fill
        }
        return fill
    })

    let tag: String
    var isSuggestion = false
    var help: String?
    var isFocused = false
    /// Takes the tag off the note, from the × at its end.
    var remove: (() -> Void)?
    let action: () -> Void
    @State private var isHovering = false

    /// A tag as a word alone, without its pill (one suggested keeps its outline).
    private var isWord: Bool { !isSuggestion && LightLook.now.tags == .word }
    private var isChip: Bool { !isSuggestion && LightLook.now.tags == .chip }

    var body: some View {
        chip
            .modifier(PillRemove(help: "Remove “\(tag)” from this note", isShown: isHovering, remove: remove))
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private var chip: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSuggestion {
                    Image(systemName: "sparkle").font(.system(size: 9)).foregroundStyle(Color.accentColor)
                    Text(tag).lineLimit(1).truncationMode(.tail)
                } else {
                    TagLabel(name: tag)
                }
            }
            .offset(y: isChip && LightLook.now.isOneShape ? -PaneTab.titleRaise : 0)
            .font(.system(size: isWord ? NSFont.systemFontSize : LightLook.now.tags == .chip ? 12 : 12.5))
            .foregroundStyle(isChip || isWord && LightLook.now.colorsProperties ? AnyShapeStyle(Color.accentColor)
                             : isSuggestion || isWord ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .padding(.leading, isWord ? 0 : Self.iconInset)
            .padding(.trailing, isWord ? 0 : Self.textInset)
            .frame(height: Self.height)
            .frame(maxWidth: 260, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(PillFade(isFaded: (isHovering || isChip && ChipRemove.showsHovers) && remove != nil))
            .background {
                if isSuggestion {
                    ChipShape.tag.strokeBorder(Color.secondary.opacity(isHovering ? 0.7 : 0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                } else if isWord {
                    // Lit a little past its edges, as a fact is.
                    RoundedRectangle(cornerRadius: chipCorner(5), style: .continuous).fill(Color.primary.opacity(isHovering ? 0.07 : 0)).padding(.horizontal, -4)
                } else if isChip {
                    ChipFace(isLit: isHovering)
                } else {
                    Capsule().fill(Self.fill)
                    Capsule().fill(Color.primary.opacity(isHovering ? 0.06 : 0))
                }
            }
            .overlay { if isFocused { ChipShape.tag.strokeBorder(Color.accentColor, lineWidth: 2) } }
            .contentShape(ChipShape.tag)
        }
        .buttonStyle(.plain)
        .help(help ?? "Open “\(tag)”")
        .accessibilityLabel(help ?? "Tag: \(tag)")
    }
}

/// What the line under the title leaves out (when it was made, its type, its other names), from
/// its ⋯: a name and value each. Click one to edit it here.
private struct OtherProperties: View {
    let properties: [Frontmatter.Property]
    @ObservedObject var session: EditorSession
    let order: [String]
    let topics: TopicSuggester
    let look: (Frontmatter.Property) -> FactView.Look
    let menu: (Frontmatter.Property) -> AnyView
    @State private var editing: Frontmatter.Property.ID?
    /// The row the keyboard's on. The first has it as this opens, which isn't shown: only once
    /// Tab has moved it. (By shading, as the system's ring doesn't suit the pop-out's corners.)
    @FocusState private var focused: Frontmatter.Property.ID?
    @State private var hasMoved = false
    @FocusState private var isOnBack: Bool

    var body: some View {
        // (From the note, not those left out: given its first value, it can move up to the line.)
        if let editing, let property = session.frontmatter?.properties.first(where: { $0.id == editing }) {
            VStack(alignment: .leading, spacing: 0) {
                Button { self.editing = nil } label: {
                    Label("Other properties", systemImage: "chevron.left").font(.callout).foregroundStyle(isOnBack ? .primary : .secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($isOnBack)
                .focusEffectDisabled()
                .padding([.top, .horizontal], 12)
                ChipEditor(chip: .init(key: property.key, property: property, isPrompt: false), session: session, order: order, topics: topics)
            }
        } else if properties.isEmpty {
            Text("No other properties").foregroundStyle(.secondary).padding(14)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(properties) { property in
                    Row(name: PropertyChipsRow.said(property.key), look: look(property), isRevealed: session.revealedProperty == property.key,
                        isFocused: hasMoved && focused == property.id) { editing = property.id }
                        .focused($focused, equals: property.id)
                        .focusEffectDisabled()
                        .contextMenu { menu(property) }
                }
            }
            .padding(Corners.popoverInset(6))
            .frame(width: 280)
            .onChange(of: focused) { old, new in if old != nil, new != nil { hasMoved = true } }
        }
    }

    private struct Row: View {
        let name: String
        let look: FactView.Look
        let isRevealed: Bool
        let isFocused: Bool
        let action: () -> Void
        @State private var isHovering = false

        var body: some View {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(name).foregroundStyle(.secondary).lineLimit(1).frame(width: 92, alignment: .leading)
                    Text(look.isPrompt ? "Empty" : look.text)
                        .foregroundStyle(look.isPrompt ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background {
                    RoundedRectangle(cornerRadius: menuCorner(5), style: .continuous)
                        .fill(isRevealed ? Color(nsColor: .findHighlightColor).opacity(0.8) : Color.primary.opacity(isHovering || isFocused ? 0.07 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help(look.isPrompt ? "Edit \(name.lowercased())" : look.help)
        }
    }
}

/// A chip's popover: what it is, and its value to edit, to suit its type.
private struct ChipEditor: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let chip: PropertyChips.Chip
    @ObservedObject var session: EditorSession
    let order: [String]
    @ObservedObject var topics: TopicSuggester

    /// The property, or an empty one of the vault's type for one the note lacks.
    private var property: Frontmatter.Property {
        chip.property ?? .missing(chip.key, isList: type.isList)
    }
    private var type: PropertyType {
        chip.property.map(model.store.propertyTypes.type(of:))
            ?? model.store.propertyTypes.type(forKey: chip.key) ?? PropertyType.suggested(forKey: chip.key)
    }

    @State private var isPlacingTopic = false
    private var isTopics: Bool { chip.key.lowercased() == TopicSuggester.property }

    var body: some View {
        let kind = model.store.pointTypes.definition(forKey: chip.key)
        VStack(alignment: .leading, spacing: 8) {
            Text(PropertyChipsRow.said(chip.key))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            if type == .date {
                dates
            } else if let choices = choices(kind) {
                ChipChoices(value: property.values.first ?? "", choices: choices) { value in
                    set(value.map { [$0] } ?? [])
                    dismiss()
                }
            } else if isTopics, !model.store.topicTree.isEmpty {
                TopicPicker(values: PropertyValue.items(of: property, as: .list).filter { !$0.isEmpty }, isPlacing: $isPlacingTopic) { set($0) }
            } else {
                PropertyValue(property: property, type: type, kind: kind, session: session, order: order)
                    .frame(maxWidth: .infinity, minHeight: type == .checkbox || kind?.type == .rating ? 22 : 84, alignment: .topLeading)
            }
            if isTopics, !isPlacingTopic { suggested }
        }
        .padding(Corners.popoverInset(12))
        .frame(width: type == .date ? nil : isTopics ? 320 : 280, alignment: .leading)
    }

    /// Tags it might have too, from its text as it is now.
    @ViewBuilder private var suggested: some View {
        let listed = topics.listed(having: TopicSuggester.topics(in: session.frontmatter))
        Group {
            if !listed.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Suggested")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    PropertyFlow(spacing: 5) {
                        ForEach(listed) { suggestion in
                            TagChip(tag: suggestion.name, isSuggestion: true, help: suggestion.why) {
                                TopicSuggester.add(suggestion, to: session, order: order)
                            }
                        }
                    }
                }
            }
        }
        .task { await topics.work(out: session, store: model.store) }
    }

    /// The values to pick from: a choice's own, or, for text a vault gives only a few values
    /// (`status`), those.
    private func choices(_ kind: PointTypes.Definition?) -> [String]? {
        if let kind { return kind.type == .choice ? kind.choices ?? model.store.propertyValueList(chip.key).map(\.value) : nil }
        guard type == .text else { return nil }
        let used = model.store.propertyValueList(chip.key)
        guard (2...12).contains(used.count), used.contains(where: { $0.count > 2 }),
              !used.contains(where: { $0.value.contains("[[") || $0.value.contains("://") }) else { return nil }
        return used.map(\.value)
    }

    @ViewBuilder private var dates: some View {
        let value = property.values.first.flatMap { PropertyDate.parse($0) }
        MonthPicker(date: Binding(get: { value?.date ?? Date() }, set: { set([PropertyDate.format($0, like: value)]) }))
        HStack {
            Button("Today") {
                set([PropertyDate.format(Date(), like: value)])
                dismiss()
            }
            Spacer()
            if !property.values.isEmpty {
                Button("Clear") {
                    set([])
                    dismiss()
                }
            }
        }
        .controlSize(.small)
    }

    private func set(_ values: [String]) {
        session.setProperty(chip.key, to: values, isList: type.isList, order: order)
    }
}

/// A value picked from a few, or typed: what's typed narrows them, and Return takes the one
/// highlighted, or what's typed if it's none of them.
private struct ChipChoices: View {
    let value: String
    let choices: [String]
    /// Nil clears it.
    let pick: (String?) -> Void
    @State private var typed = ""
    @State private var highlighted: Int?
    @FocusState private var isTyping: Bool

    private var rows: [String] {
        typed.isEmpty ? choices : choices.filter { $0.localizedCaseInsensitiveContains(typed) }
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: 6) {
            TextField("Choose or type", text: $typed)
                .focused($isTyping)
                .onAppear { DispatchQueue.main.async { isTyping = true } }
                .onChange(of: typed) { _, new in highlighted = new.isEmpty || self.rows.isEmpty ? nil : 0 }
                .onSubmit {
                    let new = typed.trimmingCharacters(in: .whitespaces)
                    if let highlighted, rows.indices.contains(highlighted) { pick(rows[highlighted]) } else if !new.isEmpty { pick(new) } else if highlighted == rows.count, !value.isEmpty { pick(nil) }
                }
                .onKeyPress(.downArrow) { move(1, among: rows.count + (typed.isEmpty && !value.isEmpty ? 1 : 0)) }
                .onKeyPress(.upArrow) { move(-1, among: rows.count + (typed.isEmpty && !value.isEmpty ? 1 : 0)) }
                .modifier(PopoutField(finds: true))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element) { index, choice in
                        ChipChoiceRow(label: choice, isOn: choice.caseInsensitiveCompare(value) == .orderedSame, isHighlighted: highlighted == index) { pick(choice) }
                            .lightsWhenPointedAt(index, $highlighted)
                    }
                    if !value.isEmpty, typed.isEmpty {
                        ChipChoiceRow(label: "None", isOn: false, isQuiet: true, isHighlighted: highlighted == rows.count) { pick(nil) }
                            .lightsWhenPointedAt(rows.count, $highlighted)
                    }
                }
            }
            .frame(height: CGFloat(min(choices.count + (value.isEmpty ? 0 : 1), 10)) * ChipChoiceRow.height)
        }
    }

    private func move(_ step: Int, among count: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        highlighted = highlighted.map { ($0 + step + count) % count } ?? (step > 0 ? 0 : count - 1)
        return .handled
    }
}

private struct ChipChoiceRow: View {
    static let height: CGFloat = 24
    let label: String
    let isOn: Bool
    var isQuiet = false
    let isHighlighted: Bool
    let action: () -> Void

    var body: some View {
        let isLit = isHighlighted
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).opacity(isOn ? 1 : 0).frame(width: 12)
                Text(label).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isLit ? AnyShapeStyle(.white) : isQuiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 6)
            .frame(height: Self.height)
            .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: menuCorner(5), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Takes the keyboard while it's on a chip. Everything stops here: the chips are inside the
/// note's text view, so a key passed on would be typed into the note.
private struct ChipKeys: NSViewRepresentable {
    enum Key { case next, left, right, open, text }
    let press: (Key) -> Void
    let leave: () -> Void

    func makeNSView(context: Context) -> KeyView { KeyView() }
    func updateNSView(_ view: KeyView, context: Context) { (view.press, view.leave) = (press, leave) }

    final class KeyView: NSView {
        var press: (Key) -> Void = { _ in }
        var leave: () -> Void = {}

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window else { return }
                window.makeFirstResponder(self)
            }
        }

        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 48: press(event.modifierFlags.contains(.shift) ? .left : .next) // Tab
            case 123: press(.left)
            case 124: press(.right)
            case 36, 49, 76, 125: press(.open) // Return, Space, Enter, ↓
            case 53: press(.text) // Escape
            default: break
            }
        }

        override func selectAll(_ sender: Any?) {}
        @objc func cut(_ sender: Any?) {}
        @objc func copy(_ sender: Any?) {}
        @objc func paste(_ sender: Any?) {}
        @objc func delete(_ sender: Any?) {}

        override func resignFirstResponder() -> Bool {
            DispatchQueue.main.async { [weak self] in self?.leave() }
            return true
        }
    }
}
