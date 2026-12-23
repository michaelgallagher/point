import IndexKit
import SwiftUI
import VaultKit

/// A note's properties as chips under its title, in its type's order. Click one to edit it in
/// a popover. One the type expects and the note lacks is dashed ("+ people"). The rest are in
/// the table, which ⋯ (or View › Show All Properties) opens. Tab from the title comes here:
/// Tab and the arrows move along, Return opens one, and Tab past the end goes to the text.
/// A note with no topics is offered one or two (see `TopicSuggester`), dashed with a sparkle:
/// a click adds one. A note with no properties has the row too, to give it some.
struct PropertyChipsRow: View {
    @EnvironmentObject private var model: VaultModel
    let frontmatter: Frontmatter
    @ObservedObject var session: EditorSession
    let entries: Int
    /// A note with nothing to show: it's asked for its type, and there's no table to open.
    var isBare = false
    let showAll: () -> Void

    /// The chip being edited, by its ID.
    @State private var editing: String?
    /// The chip the keyboard is on.
    @State private var focused: String?
    @StateObject private var topics = TopicSuggester()

    private static let addID = "+"

    /// What the topics are worked out from anew: another note, its text arriving, or a new title.
    private struct TopicsKey: Hashable {
        let note: Note.ID, title: String, isLoaded: Bool
    }

    var body: some View {
        let expected = model.store.expectedProperties(of: frontmatter)
        let shown = PropertyChips(frontmatter, title: session.note.title, order: expected.order,
                                  prompts: expected.prompts + (isBare ? [model.store.kinds.property] : []))
        let offered = topics.offered(having: TopicSuggester.topics(in: frontmatter))
        // Beside the note's topics (or the prompt for them), else last.
        let topicsChip = shown.chips.first { $0.key.lowercased() == TopicSuggester.property }?.id ?? shown.chips.last?.id
        let ids = shown.chips.flatMap { [$0.id] + ($0.id == topicsChip ? offered.map(Self.id) : []) }
        PropertyFlow(spacing: 5) {
            ForEach(shown.chips) { chip in
                PropertyChipView(look: look(of: chip), isFocused: focused == chip.id, isOpen: editing == chip.id) { editing = chip.id }
                    .popover(isPresented: Binding(get: { editing == chip.id }, set: { if !$0, editing == chip.id { editing = nil } }), arrowEdge: .bottom) {
                        ChipEditor(chip: chip, session: session, order: expected.order, topics: topics)
                            .environmentObject(model)
                    }
                    .contextMenu { menu(for: chip) }
                if chip.id == topicsChip {
                    ForEach(offered) { suggestion($0, order: expected.order) }
                }
            }
            quiet("plus", help: "Add a property", isFocused: focused == Self.addID, action: add)
            if shown.others > 0, !isBare {
                quiet("ellipsis", help: "Show all \(frontmatter.properties.count) properties", isFocused: false, action: showAll)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The keyboard's here, not in the note's text, while a chip has it.
        .background {
            if focused != nil {
                ChipKeys(press: { key in press(key, among: ids + [Self.addID], offered: offered, order: expected.order) }, leave: { if editing == nil { focused = nil } })
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugChip"))) { note in
            guard note.object as? String == "suggested" else { return editing = note.object as? String }
            if let first = offered.first { TopicSuggester.add(first, to: session, order: expected.order) }
        }
        #endif
        .task(id: TopicsKey(note: session.note.id, title: session.note.title, isLoaded: session.isLoaded)) {
            await topics.work(out: session, store: model.store)
        }
        .onChange(of: entries) { _, _ in focused = shown.chips.first?.id ?? Self.addID }
    }

    private static func id(of suggestion: TopicSuggestion) -> String { "topic: " + suggestion.id }

    private func suggestion(_ suggestion: TopicSuggestion, order: [String]) -> some View {
        PropertyChipView(look: .init(text: suggestion.name, help: suggestion.why, isSuggestion: true),
                         isFocused: focused == Self.id(of: suggestion), isOpen: false) {
            TopicSuggester.add(suggestion, to: session, order: order)
        }
        .contextMenu {
            Button("Add to Topics") { TopicSuggester.add(suggestion, to: session, order: order) }
            Button("Don’t Suggest for This Note") { topics.turnDown(suggestion, for: session.note.id, store: model.store) }
        }
    }

    private func press(_ key: ChipKeys.Key, among ids: [String], offered: [TopicSuggestion], order: [String]) {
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
                // On to the next place, as this chip goes.
                self.focused = index + 1 < ids.count ? ids[index + 1] : Self.addID
                TopicSuggester.add(taken, to: session, order: order)
            } else {
                editing = focused
            }
        }
    }

    private func add() { NotificationCenter.default.post(name: .pointAddProperty, object: model) }

    private func quiet(_ symbol: String, help: String, isFocused: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: PropertyChipView.height)
                .overlay { if isFocused { Capsule().strokeBorder(Color.accentColor, lineWidth: 2) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder private func menu(for chip: PropertyChips.Chip) -> some View {
        if let property = chip.property, !chip.isPrompt {
            ForEach(links(of: property), id: \.target) { link in
                Button(link.url == nil ? "Open “\(link.label)”" : "Open Link") { link.open(link.target) }
            }
            Button("Edit") { editing = chip.id }
            Divider()
            Button("Clear") { session.setProperty(property.key, to: [], isList: property.isList) }
            Button("Delete Property", role: .destructive) { session.removeProperty(property.key) }
            Divider()
        }
        if !isBare { Button("Show All Properties", action: showAll) }
    }

    private func links(of property: Frontmatter.Property) -> [PropertyLink] {
        property.values.prefix(12).compactMap { value in
            PropertyLink(value, from: session.note.id, resolver: model.store.linkResolver) { target in
                let pane = model.panes.first { $0.tab.noteID == session.note.id } ?? model.panes[model.activePane]
                model.open(.note(target), from: session.note.id, inPane: pane.id)
            }
        }
    }

    // MARK: How each looks

    private func look(of chip: PropertyChips.Chip) -> PropertyChipView.Look {
        let key = chip.key, lowered = key.lowercased()
        guard let property = chip.property, !chip.isPrompt else {
            return .init(text: key.lowercased(), help: "Add \(key.lowercased())", isPrompt: true)
        }
        let type = model.store.propertyTypes.type(of: property)
        let kind = model.store.pointTypes.definition(forKey: key)
        let values = PropertyValue.items(of: property, as: type)
        let shown = values.map(NoteKinds.shownValue).filter { !$0.isEmpty }
        // People by first name and initial; the help has their full names.
        let isPeople = kind?.type == .person || lowered == "people"
        let names = isPeople ? shown.map(model.store.shortNames.shown) : shown
        let few = names.prefix(3).joined(separator: ", ") + (shown.count > 3 ? " +\(shown.count - 3)" : "")
        var look = PropertyChipView.Look(text: few, help: "\(key): \(shown.joined(separator: ", "))")
        if model.store.isNoteTypeProperty(key) {
            look.symbol = model.store.kinds.kind(named: values.first ?? "")?.shownSymbol
        } else if lowered == "status" {
            look.tint = Self.statusTint(values.first ?? "")
        } else if isPeople {
            look.tint = .accentColor
        } else if kind?.type == .rating {
            look.text = String(repeating: "★", count: max(0, min(Int(Double(values.first ?? "") ?? 0), 10)))
        } else if type == .checkbox {
            look.symbol = values.first?.lowercased() == "true" ? "checkmark.square" : "square"
            look.text = key
        } else if type == .date || type == .datetime {
            look.text = Self.day(values.first ?? "")
            if lowered != "date" { look.name = key }
        } else if let url = PropertyLink.webAddress(values.first ?? "") {
            look.symbol = "globe"
            look.text = (url.host ?? "").replacingOccurrences(of: "www.", with: "")
        } else if type == .tags {
            look.text = values.prefix(3).map { "#" + $0 }.joined(separator: " ") + (values.count > 3 ? " +\(values.count - 3)" : "")
        } else if kind == nil, !type.isList, !["format", "category"].contains(lowered) {
            look.name = key
        }
        // Something shows whatever it holds (a "false" that isn't a tick box, say).
        if look.text.isEmpty { look.text = values.first ?? key }
        return look
    }

    private static func statusTint(_ status: String) -> Color? {
        switch status.lowercased() {
        case "draft", "in progress": .orange
        case "published", "done", "complete", "completed": .green
        case "idea": .purple
        default: nil
        }
    }

    /// "18 December", with the year if it isn't this one; as written if it isn't a date.
    private static func day(_ text: String) -> String {
        guard let value = PropertyDate.parse(text) else { return text }
        let style = Date.FormatStyle.dateTime.day().month(.wide)
        return value.date.formatted(Calendar.current.isDate(value.date, equalTo: Date(), toGranularity: .year) ? style : style.year())
    }
}

/// One chip: grey, tinted for people and a status, or dashed when there's nothing yet.
private struct PropertyChipView: View {
    struct Look: Equatable {
        /// Before the value, faintly, where the value alone wouldn't say what it is.
        var name: String?
        var symbol: String?
        var text: String
        var tint: Color?
        var help: String
        var isPrompt = false
        /// Point's idea, not the note's: dashed, with a sparkle.
        var isSuggestion = false
        var isDashed: Bool { isPrompt || isSuggestion }
    }

    static let height: CGFloat = 22
    private static let widest: CGFloat = 260

    let look: Look
    let isFocused: Bool
    let isOpen: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if look.isPrompt {
                    Image(systemName: "plus").font(.system(size: 8, weight: .bold))
                } else if look.isSuggestion {
                    Image(systemName: "sparkle").font(.system(size: 9)).foregroundStyle(Color.accentColor)
                } else if let symbol = look.symbol {
                    Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if let name = look.name { Text(name).foregroundStyle(.secondary) }
                Text(look.text).lineLimit(1).truncationMode(.tail)
            }
            .font(.callout)
            .foregroundStyle(look.isDashed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 9)
            .frame(height: Self.height)
            .frame(maxWidth: Self.widest, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                if look.isDashed {
                    Capsule().strokeBorder(Color.secondary.opacity(isHovering || isOpen ? 0.7 : 0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                } else {
                    Capsule().fill((look.tint ?? .primary).opacity((look.tint == nil ? 0.06 : 0.14) + (isHovering || isOpen ? 0.06 : 0)))
                }
            }
            .overlay { if isFocused { Capsule().strokeBorder(Color.accentColor, lineWidth: 2) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(look.help)
        .accessibilityLabel(look.help)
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
            Text(chip.key)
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
                    .environment(\.editsInPopover, true)
                    .frame(maxWidth: .infinity, minHeight: type == .checkbox || kind?.type == .rating ? 22 : 84, alignment: .topLeading)
            }
            if isTopics, !isPlacingTopic { suggested }
        }
        .padding(12)
        .frame(width: type == .date ? nil : isTopics ? 320 : 280, alignment: .leading)
    }

    /// Topics it might be on too, from its text as it is now.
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
                            PropertyChipView(look: .init(text: suggestion.name, help: suggestion.why, isSuggestion: true), isFocused: false, isOpen: false) {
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
        DatePicker("", selection: Binding(get: { value?.date ?? Date() }, set: { set([PropertyDate.format($0, like: value)]) }), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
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
                .textFieldStyle(.roundedBorder)
                .focused($isTyping)
                .onAppear { DispatchQueue.main.async { isTyping = true } }
                .onChange(of: typed) { _, new in highlighted = new.isEmpty || self.rows.isEmpty ? nil : 0 }
                .onSubmit {
                    let new = typed.trimmingCharacters(in: .whitespaces)
                    if let highlighted, rows.indices.contains(highlighted) { pick(rows[highlighted]) } else if !new.isEmpty { pick(new) }
                }
                .onKeyPress(.downArrow) { move(1, among: rows.count) }
                .onKeyPress(.upArrow) { move(-1, among: rows.count) }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element) { index, choice in
                        ChipChoiceRow(label: choice, isOn: choice.caseInsensitiveCompare(value) == .orderedSame, isHighlighted: highlighted == index) { pick(choice) }
                    }
                    if !value.isEmpty, typed.isEmpty {
                        ChipChoiceRow(label: "None", isOn: false, isQuiet: true, isHighlighted: false) { pick(nil) }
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
    @State private var isHovering = false

    var body: some View {
        let isLit = isHovering || isHighlighted
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).opacity(isOn ? 1 : 0).frame(width: 12)
                Text(label).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isLit ? AnyShapeStyle(.white) : isQuiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 6)
            .frame(height: Self.height)
            .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Takes the keyboard while it's on a chip. Everything stops here: the chips are inside the
/// note's text view, so a key passed on would be typed into the note (see `PropertyKeys`).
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
