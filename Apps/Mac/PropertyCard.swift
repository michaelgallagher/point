import IndexKit
import SwiftUI
import VaultKit

/// All of a note's properties under its title: a name and value each, empty ones too. What the
/// note is comes first, then its own in its order, when it was made, and a row to add one.
/// Click a value to edit it where it is; a date, a choice and tags open a pop-out, pointing at it.
/// After what can have more than one (tags, people), a + adds another.
/// Tab and the arrows go down the rows, Return edits one and goes on to the next, and Escape goes
/// to the text. Folded, it's a line (`PropertyChipsRow`).
struct PropertyCard: View {
    @EnvironmentObject private var model: VaultModel
    let frontmatter: Frontmatter
    @ObservedObject var session: EditorSession
    @ObservedObject var topics: TopicSuggester
    @ObservedObject var people: PeopleSuggester
    let entries: Int

    /// The row the keyboard's on, while nothing in it is being edited.
    @State private var focused: String?
    /// The row being edited where it is.
    @State private var editing: String?
    /// The row whose pop-out is open.
    @State private var popout: String?
    /// Whether that was opened from the keyboard, which goes back to the row as it closes.
    @State private var isKeyed = false
    /// A property the note lacks, given a row until it has a value (a type, for a note with none).
    @State private var pending: String?

    /// A line of a row, a little taller than a tag, and the room above and below it: tags in
    /// rows one after another are apart. Then a row's own shading, from its words to its ends.
    static let line: CGFloat = 22, room: CGFloat = 3, inset: CGFloat = 8
    static let nameWidth: CGFloat = 84, gap: CGFloat = 10
    private static let addID = EditorSession.addsProperty

    private struct Row: Identifiable {
        let id: String
        let property: Frontmatter.Property
        let type: PropertyType
        let kind: PointTypes.Definition?
    }

    private static func id(of property: Frontmatter.Property) -> String { property.id.lowercased() }

    private func row(_ property: Frontmatter.Property) -> Row {
        Row(id: Self.id(of: property), property: property, type: model.store.propertyTypes.type(of: property),
            kind: model.store.pointTypes.definition(forKey: property.key))
    }

    private func missing(_ key: String) -> Row {
        let type = model.store.propertyTypes.type(forKey: key) ?? PropertyType.suggested(forKey: key)
        return Row(id: key.lowercased(), property: .missing(key, isList: type.isList), type: type, kind: model.store.pointTypes.definition(forKey: key))
    }

    /// The card's rows, with one for each property the note lacks where it'll be written.
    private func rows(_ card: PropertyChips.Card, adding extra: [String], to frontmatter: Frontmatter, order: [String],
                      isType: (String) -> Bool) -> [Row] {
        var rows = card.rows.map(row)
        // Last first, so those that go in the same place keep their order.
        for key in extra.reversed() where !isType(key) {
            let place = PropertyChips.place(for: key, in: frontmatter, order: order) ?? frontmatter.properties.count
            // After the nearest before it that has a row; the type is always first.
            let before = frontmatter.properties[..<place].reversed().lazy
                .compactMap { property in rows.firstIndex { $0.id == Self.id(of: property) } }.first
            rows.insert(missing(key), at: before.map { $0 + 1 } ?? (rows.first.map { isType($0.property.key) } == true ? 1 : 0))
        }
        return extra.filter(isType).map(missing) + rows
    }

    var body: some View {
        let store = model.store
        let card = PropertyChips.Card(frontmatter, title: session.note.title, typeKey: store.kinds.property)
        let order = store.expectedProperties(of: frontmatter).order
        let readKey = store.kinds.kind(named: store.noteType(of: frontmatter))?.read?.lowercased()
        let offered = topics.offered(having: TopicSuggester.topics(in: frontmatter))
        let named = people.offered(having: PeopleSuggester.people(in: frontmatter))
        let present = Set(frontmatter.properties.map { $0.key.lowercased() })
        // Rows for what's suggested or asked for, where the note doesn't have the property yet.
        let extra = [offered.isEmpty ? nil : PropertyChips.tagsKey, named.isEmpty ? nil : PeopleSuggester.property, pending]
            .compactMap { $0 }.reduce(into: [String]()) { keys, key in
                if !present.contains(key.lowercased()), !keys.contains(where: { $0.lowercased() == key.lowercased() }) { keys.append(key) }
            }
        let isType = { (key: String) in key.lowercased() == store.kinds.property.lowercased() }
        let rows = rows(card, adding: extra, to: frontmatter, order: order, isType: isType)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                rowView(row, among: rows, order: order, isRead: row.id == readKey, offered: row.id == PropertyChips.tagsKey ? offered : [],
                        named: row.id == PeopleSuggester.property ? named : [])
            }
            AddPropertyRow(session: session, order: order, isEditing: Binding(get: { editing == Self.addID }, set: { edit(Self.addID, $0) }), isFocused: focused == Self.addID,
                           go: { go(to: $0) }, leave: { move(from: Self.addID, by: $0, among: rows) })
        }
        .font(.system(size: NSFont.systemFontSize))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if focused != nil, popout == nil {
                ChipKeys(press: { press($0, among: rows) }, leave: { if popout == nil { focused = nil } })
            }
        }
        .onAppear { takeAsked(among: rows) }
        .onChange(of: session.askedProperty) { _, _ in takeAsked(among: rows) }
        .onChange(of: entries) { _, _ in focused = rows.first?.id ?? Self.addID }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugChip"))) { note in
            switch note.object as? String {
            case "suggested": if let first = offered.first { TopicSuggester.add(first, to: session, order: order) }
            case "person": if let first = named.first { PeopleSuggester.add(first, to: session, store: store, order: order) }
            case "point": break
            case "text": toText()
            case "next": if let at = editing ?? focused { move(from: at, by: 1, among: rows) }
            case let id?: go(to: id)
            default: break
            }
            DispatchQueue.main.async { Trace.mark("card: rows \(rows.map(\.id)), editing \(editing ?? "-"), on \(focused ?? "-"), pop-out \(popout ?? "-")") }
        }
        #endif
    }

    // MARK: Getting about

    private func takeAsked(among rows: [Row]) {
        guard let place = session.askedProperty?.lowercased() else { return }
        if place != Self.addID, !frontmatter.properties.contains(where: { Self.id(of: $0) == place }) { pending = place }
        // (Not while the card's still being made.)
        DispatchQueue.main.async {
            session.askedProperty = nil
            go(to: place)
        }
    }

    private func edit(_ id: String, _ isOn: Bool) {
        if isOn { (editing, focused, popout) = (id, nil, nil) } else if editing == id { editing = nil }
    }

    /// Edits a row, in place or in its pop-out.
    private func go(to id: String, keyed: Bool = false) {
        guard id != Self.addID else { return edit(id, true) }
        let property = frontmatter.properties.first { Self.id(of: $0) == id }
        let row = property.map(row) ?? missing(id)
        if PropertyChips.isNested(row.property) { return }
        if row.kind?.type == .rating || row.type == .checkbox {
            (editing, popout, focused) = (nil, nil, id)
        } else if opensPopout(row) {
            (editing, popout, isKeyed) = (nil, id, keyed)
        } else {
            edit(id, true)
        }
    }

    private func opensPopout(_ row: Row) -> Bool {
        switch row.type {
        case .date, .datetime, .tags: true
        default: ChipEditor.choices(for: row.property.key, type: row.type, kind: row.kind, store: model.store) != nil
        }
    }

    /// On to the next row, or back one: ready to type in, or lit, if it opens a pop-out.
    private func move(from id: String, by step: Int, among rows: [Row]) {
        let ids = rows.map(\.id) + [Self.addID]
        guard let index = ids.firstIndex(of: id) else { return }
        guard ids.indices.contains(index + step) else {
            if step > 0 { toText() } else { (editing, focused) = (nil, ids.first) }
            return
        }
        let next = ids[index + step]
        if next == Self.addID || rows.first(where: { $0.id == next }).map({ !opensPopout($0) && $0.type != .checkbox && $0.kind?.type != .rating && !PropertyChips.isNested($0.property) }) == true {
            edit(next, true)
        } else {
            (editing, focused) = (nil, next)
        }
    }

    /// Done here: a note unfolded only for now folds again.
    private func toText() {
        (editing, focused) = (nil, nil)
        if session.unfoldsProperties { session.foldingProperties { session.unfoldsProperties = false } }
        session.focusText()
    }

    /// The keyboard, on a row that isn't being typed in.
    private func press(_ key: ChipKeys.Key, among rows: [Row]) {
        guard let focused else { return }
        let ids = rows.map(\.id) + [Self.addID], index = ids.firstIndex(of: focused) ?? 0
        switch key {
        case .next: move(from: focused, by: 1, among: rows)
        case .back: move(from: focused, by: -1, among: rows)
        case .down, .right: self.focused = ids[min(index + 1, ids.count - 1)]
        case .up, .left: self.focused = ids[max(index - 1, 0)]
        case .text: toText()
        case .open:
            if let row = rows.first(where: { $0.id == focused }), row.type == .checkbox, row.kind == nil {
                set(row, to: [row.property.values.first?.lowercased() == "true" ? "false" : "true"], order: [])
            } else {
                go(to: focused, keyed: true)
            }
        }
    }

    // MARK: A row

    private func set(_ row: Row, to values: [String], order: [String]) {
        session.setProperty(row.property.key, to: values, isList: row.type.isList, order: order)
    }

    private func rowView(_ row: Row, among rows: [Row], order: [String], isRead: Bool, offered: [TopicSuggestion], named: [String]) -> some View {
        let takesMore = row.type.isList && !PropertyChips.isEmpty(row.property) && !PropertyChips.isNested(row.property)
        return CardRow(name: PropertyChipsRow.said(row.property.key), isFocused: focused == row.id, isOpen: popout == row.id, isEditing: editing == row.id,
                       isRevealed: session.revealedProperty == row.property.key, edit: { go(to: row.id) }) {
            if editing == row.id {
                PropertyValue(property: row.property, type: row.type, kind: row.kind, session: session, order: order)
                    .environment(\.rowEditing, RowEditing(done: { move(from: row.id, by: 1, among: rows) }, left: { edit(row.id, false) }))
                    .onKeyPress(keys: [.tab]) { press in
                        move(from: row.id, by: press.modifiers.contains(.shift) ? -1 : 1, among: rows)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        (editing, focused) = (nil, row.id)
                        return .handled
                    }
            } else {
                PropertyFlow(spacing: 5, lineSpacing: Self.room * 2 + Self.line - TagChip.height, wrapsWide: true) {
                    value(row, order: order, isRead: isRead)
                    if takesMore {
                        AddChip(help: "Add to \(row.property.key.lowercased())") { go(to: row.id) }.pointedAtByPopout()
                    }
                    ForEach(offered) { OfferedTag(suggestion: $0, topics: topics, session: session, order: order) }
                    ForEach(named, id: \.self) { OfferedPerson(name: $0, people: people, session: session, order: order) }
                }
            }
        }
        .overlayPreferenceValue(PopoutPlace.self) { place in
            // The pop-out's own place, over what it's for: the same view as that changes under it.
            GeometryReader { proxy in
                let at = place.map { proxy[$0] } ?? CGRect(origin: .zero, size: proxy.size)
                Color.clear
                    .frame(width: at.width, height: at.height)
                    .popover(isPresented: Binding(get: { popout == row.id }, set: { if !$0 { closePopout(row.id) } }), arrowEdge: .bottom) {
                        ChipEditor(chip: .init(key: row.property.key, property: frontmatter.properties.first { Self.id(of: $0) == row.id }, isPrompt: false), session: session, order: order, topics: topics)
                            .environmentObject(model)
                    }
                    .position(x: at.midX, y: at.midY)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contextMenu {
            if frontmatter.properties.contains(where: { Self.id(of: $0) == row.id }) {
                PropertyMenu(property: row.property, session: session) { go(to: row.id) }
            }
        }
    }

    private func closePopout(_ id: String) {
        guard popout == id else { return }
        popout = nil
        if isKeyed { focused = id }
        isKeyed = false
    }

    @ViewBuilder private func value(_ row: Row, order: [String], isRead: Bool) -> some View {
        let property = row.property, values = PropertyValue.items(of: property, as: row.type)
        if PropertyChips.isNested(property) {
            Text("Edit in Markdown").foregroundStyle(.tertiary)
        } else if row.kind?.type == .rating {
            RatingValue(value: values.first.flatMap { Double($0) }.map { Int($0.rounded()) } ?? 0, stars: row.kind?.stars ?? 5) { set(row, to: $0 == 0 ? [] : [String($0)], order: order) }
        } else if row.type == .checkbox, !PropertyChips.isEmpty(property) {
            Toggle(row.property.key, isOn: Binding(get: { values.first?.lowercased() == "true" }, set: { set(row, to: [$0 ? "true" : "false"], order: order) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
        } else if PropertyChips.isEmpty(property) {
            if isRead {
                HStack(spacing: 10) {
                    Text("Unread").foregroundStyle(.tertiary).pointedAtByPopout()
                    Button("Mark read") { set(row, to: [NoteKinds.day()], order: order) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }
            } else {
                Text("Add").foregroundStyle(.tertiary).pointedAtByPopout()
            }
        } else if row.type == .tags {
            ForEach(values, id: \.self) { tag in
                NoteTagChip(tag: tag, tags: values, frontmatter: frontmatter, session: session) { go(to: row.id) }
            }
        } else if row.type == .date || row.type == .datetime {
            Text(Self.date(values.first ?? "", isTheNotes: row.id == "date")).pointedAtByPopout()
        } else if row.type.isList || values.contains(where: { PropertyLink($0, in: session, model: model) != nil }) {
            // Each link opens; beside them edits.
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                HStack(spacing: 0) {
                    if let link = PropertyLink(value, in: session, model: model) { CardLink(link: link) } else { Text(value).lineLimit(1) }
                    if index + 1 < values.count { Text(",") }
                }
            }
        } else if ChipEditor.isStatus(property.key), let status = values.first {
            HStack(spacing: 6) {
                StatusDot(colour: FactView.Look.statusColour(status))
                Text(status).lineLimit(1)
            }
            .pointedAtByPopout()
        } else {
            Text(values.joined(separator: ", ")).lineLimit(6).multilineTextAlignment(.leading).padding(.vertical, 3).pointedAtByPopout()
        }
    }

    private static func date(_ text: String, isTheNotes: Bool) -> String {
        guard let value = PropertyDate.parse(text) else { return text }
        return FactView.Look.day(text, isTheNotes: isTheNotes, alwaysHasYear: false) + (value.hasTime ? ", " + value.date.formatted(date: .omitted, time: .shortened) : "")
    }
}

/// Where a row's pop-out points: at its value, or the + after several.
private struct PopoutPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

private extension View {
    func pointedAtByPopout() -> some View { anchorPreference(key: PopoutPlace.self, value: .bounds) { $0 } }
}

/// A link in a value: a note or person by name, or a web address without its `https://`.
private struct CardLink: View {
    let link: PropertyLink

    var body: some View {
        if let url = link.url {
            Button { NSWorkspace.shared.open(url) } label: {
                Text(link.label.replacing(/^https?:\/\/(www\.)?/.ignoresCase(), with: "")).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(Color(nsColor: .linkColor))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("Open \(link.target)")
        } else {
            link.text
        }
    }
}

/// A row of the card: its name, and its value or the editor for it.
private struct CardRow<Value: View>: View {
    let name: String
    let isFocused: Bool
    let isOpen: Bool
    let isEditing: Bool
    var isRevealed = false
    let edit: () -> Void
    @ViewBuilder let value: Value
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: PropertyCard.gap) {
            Text(name)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: PropertyCard.nameWidth, height: PropertyCard.line, alignment: .leading)
                .help(name.count > 11 ? name : "")
            value
                .frame(maxWidth: .infinity, minHeight: PropertyCard.line, alignment: .leading)
        }
        .padding(.horizontal, PropertyCard.inset)
        .padding(.vertical, PropertyCard.room)
        .background {
            let shape = RoundedRectangle(cornerRadius: NoteProperties.rowCorner, style: .continuous)
            shape.fill(Color.primary.opacity(isOpen || isEditing ? 0.06 : isHovering ? 0.04 : 0))
                .overlay { shape.fill(Color(nsColor: .findHighlightColor).opacity(isRevealed ? 0.8 : 0)) }
                .animation(.easeOut(duration: isRevealed ? 0.1 : 0.6), value: isRevealed)
                .overlay { if isFocused { shape.strokeBorder(Color.accentColor, lineWidth: 2) } }
        }
        .contentShape(Rectangle())
        .onTapGesture { if !isEditing { edit() } }
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .accessibilityAction(named: "Edit") { edit() }
    }
}

/// The card's last row, to add a property: type a name, then its value in the row it gets; or
/// both at once (`published: 2019`), as in the search field. What the type usually has comes first,
/// then the vault's other names, the most used first. A web address alone is the note's source.
private struct AddPropertyRow: View {
    @EnvironmentObject private var model: VaultModel
    @ObservedObject var session: EditorSession
    let order: [String]
    @Binding var isEditing: Bool
    let isFocused: Bool
    /// To a row, to give it its value.
    let go: (String) -> Void
    /// To the row before (-1), or the text (1).
    let leave: (Int) -> Void
    @State private var typed = ""
    /// Worked out as what's typed changes, not each time the row's drawn.
    @State private var options: [Option] = []
    @State private var highlighted: Int?
    @State private var isHovering = false
    @FocusState private var isTyping: Bool

    private struct Option: Identifiable, Equatable {
        let name: String
        var symbol: String
        var value: String?
        var isNew = false
        var id: String { (isNew ? "new " : "") + name.lowercased() }
        var label: String { value.map { "\(PropertyChipsRow.said(name)): \($0)" } ?? (isNew ? "New property “\(name)”" : PropertyChipsRow.said(name)) }
    }

    private static let most = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if isEditing {
                    TextField("", text: $typed)
                        .textFieldStyle(.plain)
                        .modifier(PropertyPlaceholder(text: "Property, or property: value", isShown: typed.isEmpty))
                        .accessibilityLabel("Add property")
                        .focused($isTyping)
                        .onAppear {
                            work()
                            DispatchQueue.main.async { isTyping = true }
                        }
                        .onChange(of: typed) { _, _ in work() }
                        .onChange(of: session.frontmatter) { _, _ in work() }
                        .onChange(of: isTyping) { _, typing in if !typing { close() } }
                        .onSubmit(take)
                        .onKeyPress(.downArrow) { move(1) }
                        .onKeyPress(.upArrow) { move(-1) }
                        .onKeyPress(keys: [.tab]) { press in
                            if press.modifiers.contains(.shift) { typed = ""; leave(-1) } else if typed.isEmpty { leave(1) } else { take() }
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            if typed.isEmpty { leave(1) } else { typed = "" }
                            return .handled
                        }
                } else {
                    Text("+ Add property").foregroundStyle(isHovering ? .secondary : .tertiary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: PropertyCard.line, alignment: .leading)
            .padding(.horizontal, PropertyCard.inset)
            .padding(.vertical, PropertyCard.room)
            .background {
                let shape = RoundedRectangle(cornerRadius: NoteProperties.rowCorner, style: .continuous)
                shape.fill(Color.primary.opacity(isEditing ? 0.06 : isHovering ? 0.04 : 0))
                    .overlay { if isFocused { shape.strokeBorder(Color.accentColor, lineWidth: 2) } }
            }
            .contentShape(Rectangle())
            .onTapGesture { if !isEditing { isEditing = true } }
            .onHover { isHovering = $0 }
            .accessibilityAddTraits(.isButton)

            if isEditing {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    Button { take(option) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: option.symbol).font(.system(size: 11)).frame(width: 16)
                                .foregroundStyle(highlighted == index ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            Text(option.label).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(highlighted == index ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .padding(.horizontal, PropertyCard.inset)
                        .frame(height: 24)
                        .background(highlighted == index ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: chipCorner(5), style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .lightsWhenPointedAt(index, $highlighted)
                }
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugAdding"))) { note in
            // "name sta", "down", "take" (Return).
            let words = (note.object as? String ?? "").split(separator: " ", maxSplits: 1).map(String.init)
            switch words.first {
            case "name": typed = words.count > 1 ? words[1] : ""; work()
            case "down": _ = move(1)
            case "take": take()
            default: break
            }
            Trace.mark("adding “\(typed)”: listed \(options.map(\.label)), on \(highlighted ?? -1)")
        }
        #endif
    }

    /// The keyboard's gone elsewhere: what was typed goes too.
    private func close() {
        typed = ""
        isEditing = false
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard !options.isEmpty else { return .ignored }
        highlighted = highlighted.map { ($0 + step + options.count) % options.count } ?? (step > 0 ? 0 : options.count - 1)
        return .handled
    }

    // MARK: What's listed

    private func existing(_ name: String) -> Frontmatter.Property? {
        session.frontmatter?.properties.first { $0.key.lowercased() == name.lowercased() }
    }

    /// As the note spells it, else its type's template, else the vault, else as typed.
    private func spelled(_ name: String) -> String {
        let low = name.lowercased()
        return existing(name)?.key ?? order.first { $0.lowercased() == low } ?? model.store.propertySummaries.first { $0.id == low }?.name ?? name
    }

    private func type(of name: String) -> PropertyType? {
        model.store.pointTypes.definition(forKey: name)?.type.baseType ?? model.store.propertyTypes.type(forKey: name)
    }

    private func symbol(of name: String) -> String {
        model.store.pointTypes.definition(forKey: name)?.type.symbol ?? (type(of: name) ?? .suggested(forKey: name)).symbol
    }

    private func work() {
        let entry = PropertyEntry(typed), low = entry.name.lowercased()
        var found: [Option] = []
        if let value = entry.value, !low.isEmpty {
            let name = spelled(entry.name)
            found = [Option(name: name, symbol: symbol(of: name), value: value)]
        } else {
            // What the note gives a value already is only listed when it's typed in full.
            let taken = Set((session.frontmatter?.properties ?? []).filter { !PropertyChips.isEmpty($0) }.map { $0.key.lowercased() })
            var seen = Set<String>()
            let names = (low.isEmpty ? order : order + model.store.propertySummaries.map(\.name))
                .filter { ($0.lowercased() == low || !taken.contains($0.lowercased())) && seen.insert($0.lowercased()).inserted }
            let starts = names.filter { $0.lowercased().hasPrefix(low) }
            let has = low.isEmpty ? [] : names.filter { !$0.lowercased().hasPrefix(low) && $0.lowercased().contains(low) }
            found = (starts + has).prefix(Self.most).map { Option(name: $0, symbol: symbol(of: $0)) }
            if !low.isEmpty, !names.contains(where: { $0.lowercased() == low }) { found.append(Option(name: entry.name, symbol: "plus", isNew: true)) }
        }
        if found != options { options = found }
        highlighted = low.isEmpty || found.isEmpty ? nil : 0
    }

    // MARK: Adding it

    private func take() {
        if let highlighted, options.indices.contains(highlighted) { take(options[highlighted]) } else if typed.isEmpty { leave(1) }
    }

    private func take(_ option: Option) {
        let name = option.name, own = existing(name), known = type(of: name)
        guard let value = option.value else {
            let type = known ?? .suggested(forKey: name), isFirst = session.frontmatter?.properties.isEmpty ?? true
            if own == nil { session.setProperty(name, to: [], isList: type.isList, order: order, keepsEmpty: true) }
            typed = ""
            // Once its row is there. (The first a note's given brings a new card, which is asked for it.)
            let id = (own?.id ?? name).lowercased()
            if isFirst {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { session.askedProperty = id }
            } else {
                DispatchQueue.main.async { go(id) }
            }
            return
        }
        let suggested = PropertyType.suggested(forKey: name)
        let type = known ?? (suggested == .text || suggested == .date ? PropertyEntry.type(of: value) : suggested)
        guard var values = PropertyEntry.values(value, as: type) else { return NSSound.beep() }
        if let own, !PropertyChips.isEmpty(own) {
            // A list takes more; anything else keeps the value it was given, and is opened.
            guard type.isList else {
                typed = ""
                return go(own.id.lowercased())
            }
            let has = PropertyValue.items(of: own, as: type)
            values = has + written(values, of: name, as: type).filter { new in !has.contains { NoteKinds.shownValue($0).caseInsensitiveCompare(NoteKinds.shownValue(new)) == .orderedSame } }
        } else {
            values = written(values, of: name, as: type)
        }
        if known == nil, type != .text { model.store.setPropertyType(type, forKey: name) }
        session.setProperty(name, to: values, isList: type.isList, order: order)
        typed = ""
    }

    /// As the vault writes them: tags without spaces, and people and notes as links.
    private func written(_ values: [String], of name: String, as type: PropertyType) -> [String] {
        let kind = model.store.pointTypes.definition(forKey: name)?.type
        return values.map { value in
            if type == .tags { return TopicTree.cleaned(value) }
            if PropertyLink.webAddress(value) != nil { return value }
            let written = type == .text || type == .list ? model.store.writtenValue(value, of: name) : value
            guard kind == .person || kind == .note, PropertyLink.linkedName(written) == nil else { return written }
            return "[[\(model.store.linkText(forTitle: written))]]"
        }
    }
}

/// Beside a note's title: unfolds its properties into the card, or folds them into a line, for
/// every note of its type.
struct PropertiesArrow: View {
    let isOpen: Bool
    /// Turned as the properties open or fold, not as another note's shown.
    let turns: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .animation(turns ? .easeOut(duration: EditorSession.foldingTime) : nil, value: isOpen)
                .foregroundStyle(isHovering ? .secondary : .tertiary)
                .frame(width: 22, height: 22)
                .background(TopBar.hoverColor.opacity(isHovering ? 1 : 0), in: RoundedRectangle(cornerRadius: chipCorner(5), style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(isOpen ? "Minimise properties" : "Show all properties")
        .accessibilityLabel(isOpen ? "Minimise properties" : "Show all properties")
    }
}
