import IndexKit
import SwiftUI
import VaultKit

extension Notification.Name {
    /// Asks the window to show the Add Property sheet for the open note.
    static let pointAddProperty = Notification.Name("PointAddProperty")
    /// Shows all of a note's properties, or its chips again: `userInfo` has "pane".
    static let pointToggleProperties = Notification.Name("PointToggleProperties")
    /// Asks the open note to set a property: `userInfo` has "key", "values" and "isList".
    static let pointSetProperty = Notification.Name("PointSetProperty")
    /// Writes a list's properties: `noteID`, and `list`, a `ListDefinition`.
    static let pointWriteList = Notification.Name("PointWriteList")
    /// What notes embed has changed (an image loaded, a list found more notes): they restyle.
    /// Opens a list's filter window (debug): `target`, "new" or "condition:<index>".
    static let pointOpenListFilter = Notification.Name("PointOpenListFilter")
    static let pointEmbedsChanged = Notification.Name("PointEmbedsChanged")
    /// Asks a note's editor to do a Format menu command: `userInfo` has "noteID" and
    /// "action" (the command's selector, by name).
    static let pointEditorCommand = Notification.Name("PointEditorCommand")
}

/// Adds a property to the open note, creating its frontmatter if it has none. Its name is picked
/// from the vault's own, most used first and narrowed as it's typed, or is a new one; then its
/// value, from those other notes give it, or typed. Its type is the vault's for that name, if it
/// has one (as Obsidian keeps it); a new one's is asked for, and recorded for the vault.
/// ↑ and ↓ move through what's listed, Return or Tab takes one, and Return again adds it.
struct AddPropertySheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type = PropertyType.text
    /// What's typed in the value's field: for a list, the item being typed.
    @State private var text = ""
    /// A list's items so far, as the note will have them.
    @State private var items: [String] = []
    /// A value taken from the list, which may be written differently (`[[Sam Lee]]`).
    @State private var picked: Option?
    @State private var isOn = false
    @State private var date = Date()
    @State private var stars = 0
    @State private var highlighted: Int?
    @FocusState private var focus: Field?

    private enum Field { case name, value }

    /// A row of what's listed: a name, or a value.
    private struct Option: Identifiable, Equatable {
        let label: String
        /// As it's written.
        var value: String
        var symbol: String?
        var count: Int?
        var isNew = false
        var id: String { (isNew ? "new " : "") + label.lowercased() }
    }

    private static let width: CGFloat = 380
    private static var rowHeight: CGFloat { menuRow(26) }
    /// How tall the value is: more than a line, once a list's values wrap.
    @State private var valueHeight = AddPropertySheet.fieldHeight
    private static let fieldHeight: CGFloat = 28
    /// Seven rows, less what values on more lines have taken, so the window keeps still; from
    /// four, the window grows.
    private var listHeight: CGFloat {
        max(Self.rowHeight * 7 - max(valueHeight - Self.fieldHeight, 0), Self.rowHeight * 4) + 12
    }

    var body: some View {
        let options = options
        VStack(alignment: .leading, spacing: 14) {
            Text("Add property").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    label("Name")
                    keys(TextField("", text: $name).accessibilityLabel("Name").modifier(PropertyPlaceholder(text: "Find or name a property", isShown: name.isEmpty)), for: .name, options: options)
                        .onChange(of: name) { _, _ in type = knownType ?? PropertyType.suggested(forKey: key) }
                        .modifier(PopoutField())
                }
                GridRow {
                    label("Type")
                    Group {
                        if let knownType {
                            Label(kind?.type.name ?? knownType.name, systemImage: kind?.type.symbol ?? knownType.symbol)
                                .foregroundStyle(.secondary)
                                .help("The type “\(key)” has in every note")
                        } else {
                            Picker("Type", selection: $type) {
                                ForEach(PropertyType.choosable) { Label($0.name, systemImage: $0.symbol).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                    .frame(height: 28)
                }
                GridRow {
                    label(type.isList ? "Values" : "Value")
                    value(options: options).frame(maxWidth: .infinity, minHeight: Self.fieldHeight, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { valueHeight = $0 }
                }
            }
            list(options)
            HStack {
                if let problem { Text(problem).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .buttonStyle(.borderedProminent)
                    // (Not while Return would take what's highlighted, or go on to the value.)
                    .keyboardShortcut(returnAdds ? .defaultAction : nil)
                    .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: Self.width)
        // As tall as what's in it: squeezed to the height the window had, the values' box was
        // shorter than the values, which stuck out of it.
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { DispatchQueue.main.async { focus = .name } }
        .onChange(of: focus) { _, _ in highlighted = nil }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .init("PointDebugAdding"))) { note in
            // "name sta", "value dr", "down", "take" (Return), "add".
            let words = (note.object as? String ?? "").split(separator: " ", maxSplits: 1).map(String.init)
            switch words.first {
            case "name": focus = .name; name = words.count > 1 ? words[1] : ""
            case "value": focus = .value; text = words.count > 1 ? words[1] : ""
            case "down": _ = move(1, among: self.options.count)
            case "take": enter(self.options)
            case "add": add()
            default: break
            }
            Trace.mark("adding “\(name)”: focus \(String(describing: focus)), items \(items.count), listed \(self.options.count), can add \(canAdd)")
        }
        #endif
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(width: 44, alignment: .trailing) // ("Values", so "Value" doesn't move the fields.)
    }

    // MARK: What it is

    /// As the note has it if it's there and empty, else as the vault spells it, else as typed.
    /// YAML keys can't contain a colon; Obsidian also trims spaces.
    private var key: String {
        let typed = name.replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespaces)
        return existing(typed)?.key ?? model.store.propertySummaries.first { $0.id == typed.lowercased() }?.name ?? typed
    }

    private var frontmatter: Frontmatter? { (model.selectedNote?.id).flatMap(EditorSession.editing)?.frontmatter }

    private func existing(_ name: String) -> Frontmatter.Property? {
        frontmatter?.properties.first { $0.key.lowercased() == name.lowercased() }
    }

    private var kind: PointTypes.Definition? { model.store.pointTypes.definition(forKey: key) }

    /// The type the vault has for the name.
    private var knownType: PropertyType? { kind?.type.baseType ?? model.store.propertyTypes.type(forKey: key) }

    /// Whether the note gives it a value already, which adding it would replace.
    private var isTaken: Bool { existing(key).map { !PropertyChips.isEmpty($0) } ?? false }

    private var isWrongNumber: Bool {
        type == .number && kind?.type != .rating && !typedValue.isEmpty && Double(typedValue) == nil
    }

    private var typedValue: String { text.trimmingCharacters(in: .whitespaces) }

    private var canAdd: Bool { !key.isEmpty && !isTaken && !isWrongNumber }

    private var problem: String? {
        isTaken ? "This note has “\(key)” already." : isWrongNumber ? "“\(typedValue)” isn’t a number." : nil
    }

    /// Whether a value is typed, rather than picked from a month, ticked or starred.
    private var hasField: Bool {
        switch type {
        case .date, .datetime, .checkbox: false
        default: kind?.type != .rating
        }
    }

    // MARK: The value

    @ViewBuilder private func value(options: [Option]) -> some View {
        switch type {
        case .date, .datetime:
            DatePicker("Value", selection: $date, displayedComponents: type == .datetime ? [.date, .hourAndMinute] : .date)
                .datePickerStyle(.field)
                .labelsHidden()
                .fixedSize()
        case .checkbox:
            Toggle("Ticked", isOn: $isOn).toggleStyle(.checkbox)
        default:
            if let kind, kind.type == .rating {
                RatingValue(value: stars, stars: kind.stars) { stars = $0 }
            } else if type.isList {
                PropertyFlow(spacing: 4, fillsLast: true) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        PillToken(text: Self.shown(item), isTag: type == .tags) { items.remove(at: index) }
                    }
                    field("Add one or more", options: options).frame(minWidth: 90, maxWidth: .infinity).frame(height: TagChip.height)
                }
                .padding(.vertical, 3)
                .modifier(PopoutField())
            } else {
                field(type == .number ? "A number" : kind?.type == .choice ? "Choose or type" : "Empty", options: options)
                    .modifier(PopoutField())
            }
        }
    }

    private func field(_ prompt: String, options: [Option]) -> some View {
        keys(TextField("", text: $text).accessibilityLabel(type.isList ? "Values" : "Value").textFieldStyle(.plain).modifier(PropertyPlaceholder(text: items.isEmpty ? prompt : "Add another", isShown: text.isEmpty)), for: .value, options: options)
            .onChange(of: text) { _, new in
                if picked?.label != new { picked = nil }
                if type.isList, new.contains(",") { addTyped() }
            }
            // ⌫ in the empty field takes off the last item. (Mac's ⌫ sends DEL.)
            .onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}")]) { _ in
                guard type.isList, text.isEmpty, !items.isEmpty else { return .ignored }
                items.removeLast()
                return .handled
            }
    }

    /// The keys that work what's listed, on either field.
    private func keys(_ field: some View, for place: Field, options: [Option]) -> some View {
        field
            .labelsHidden()
            .focused($focus, equals: place)
            .onSubmit { enter(self.options) }
            .onKeyPress(.downArrow) { move(1, among: options.count) }
            .onKeyPress(.upArrow) { move(-1, among: options.count) }
            .onKeyPress(keys: [.tab]) { press in
                guard !press.modifiers.contains(.shift) else { return .ignored }
                if let highlighted, options.indices.contains(highlighted) {
                    take(options[highlighted])
                    return .handled
                }
                guard place == .name, !key.isEmpty else { return .ignored }
                goOn()
                return .handled
            }
            // What's typed picks the first that fits; a new name waits to be asked for.
            .onChange(of: place == .name ? name : text) { _, new in
                guard focus == place else { return }
                let options = self.options
                highlighted = new.isEmpty || options.first?.isNew != false || picked?.label == new ? nil : place == .name || type.isList ? 0 : nil
            }
    }

    private var returnAdds: Bool {
        canAdd && highlighted == nil && focus != .name && (!type.isList || typedValue.isEmpty)
    }

    /// Return: what's highlighted, or on to what's next.
    private func enter(_ options: [Option]) {
        if let highlighted, options.indices.contains(highlighted) {
            take(options[highlighted])
        } else if focus == .name {
            if !key.isEmpty, !isTaken { goOn() }
        } else if type.isList, !typedValue.isEmpty {
            addTyped()
        } else if canAdd {
            add()
        }
    }

    private func move(_ step: Int, among count: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        highlighted = highlighted.map { ($0 + step + count) % count } ?? (step > 0 ? 0 : count - 1)
        return .handled
    }

    private func take(_ option: Option) {
        if isNaming {
            if option.label.lowercased() != key.lowercased() { (text, items, picked, stars) = ("", [], nil, 0) }
            if !option.isNew { name = option.label }
            type = knownType ?? (option.isNew ? type : PropertyType.suggested(forKey: key))
            goOn()
        } else if type.isList {
            put(option.value)
            text = ""
        } else {
            picked = option
            text = option.label
        }
        highlighted = nil
    }

    /// The name's settled: on to its value.
    private func goOn() {
        name = key
        // (Once the field that suits its type is there: a list's is another than text's.)
        DispatchQueue.main.async { focus = hasField ? .value : nil }
    }

    private func put(_ item: String) {
        if !items.contains(where: { Self.shown($0).caseInsensitiveCompare(Self.shown(item)) == .orderedSame }) { items.append(item) }
    }

    /// What's typed as items, several if commas part them, each as the vault writes it.
    private func addTyped() {
        for part in text.split(separator: ",") {
            let typed = part.trimmingCharacters(in: .whitespaces)
            let item = type == .tags ? TopicTree.cleaned(typed) : typed
            if !item.isEmpty { put(written(model.store.writtenValue(item, of: key))) }
        }
        text = ""
    }

    /// People, and links to notes, are written as links.
    private func written(_ value: String) -> String {
        guard kind?.type == .person || kind?.type == .note, !value.isEmpty, PropertyLink.linkedName(value) == nil else { return value }
        return "[[\(model.store.linkText(forTitle: value))]]"
    }

    /// A value without a link's brackets.
    private static func shown(_ value: String) -> String {
        let shown = NoteKinds.shownValue(value)
        return shown.isEmpty ? value : shown
    }

    // MARK: What's listed

    /// Names are listed until one's settled on, then its values.
    private var isNaming: Bool { focus == .name || key.isEmpty }

    private var options: [Option] { isNaming ? names : hasField ? values : [] }

    /// The vault's names that fit what's typed, less those the note gives a value: those that
    /// start with it first, the most used first; then what's typed, if it's new.
    private var names: [Option] {
        let typed = name.replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespaces), low = typed.lowercased()
        let taken = Set((frontmatter?.properties ?? []).filter { !PropertyChips.isEmpty($0) }.map { $0.key.lowercased() })
        let all = model.store.propertySummaries.filter { !taken.contains($0.id) }.map { property in
            let kind = model.store.pointTypes.definition(forKey: property.name)
            let type = model.store.propertyTypes.type(forKey: property.name) ?? PropertyType.suggested(forKey: property.name)
            return Option(label: property.name, value: property.name, symbol: kind?.type.symbol ?? type.symbol, count: property.noteCount)
        }
        var rows = Self.fitting(low, in: all)
        if !low.isEmpty, !taken.contains(low), !model.store.isProperty(low) {
            rows.append(Option(label: "New property “\(typed)”", value: typed, symbol: "plus", isNew: true))
        }
        return rows
    }

    /// Values to offer: a choice's own, people, a folder's notes, or what other notes give it.
    private var values: [Option] {
        let store = model.store
        if let typing = wikiLinkBeingTyped(in: text) {
            return model.titleSuggestions(for: typing.partial).prefix(20).map { Option(label: $0, value: "[[\(store.linkText(forTitle: $0))]]", symbol: "doc.text") }
        }
        // One taken shows with the rest, ticked.
        let typed = picked == nil ? typedValue.lowercased() : ""
        switch kind?.type {
        case .person: return store.peopleSuggestions(for: typed, excluding: items, limit: 40).map { Option(label: $0, value: written($0)) }
        case .note: return store.noteSuggestions(inFolder: kind?.folder, typed: typed, limit: 40).map { Option(label: $0, value: written($0)) }
        default: break
        }
        let used = store.propertyValueList(key)
        if let choices = kind?.choices {
            let counts = Dictionary(used.map { ($0.value.lowercased(), $0.count) }) { a, _ in a }
            return Self.fitting(typed, in: choices.map { Option(label: $0, value: $0, count: counts[$0.lowercased()]) })
        }
        // Where there are many, those only one note gives (a description, say) wait to be typed.
        let offered = typed.isEmpty && used.count > 12 ? used.filter { $0.count > 1 } : used
        var seen = Set(items.map { Self.shown($0).lowercased() })
        let all = offered.map { Option(label: Self.shown($0.value), value: $0.value, count: $0.count) }.filter { seen.insert($0.label.lowercased()).inserted }
        return Self.fitting(typed, in: all)
    }

    /// Those that start with what's typed, then those with a word that does, then those with it anywhere.
    private static func fitting(_ typed: String, in options: [Option]) -> [Option] {
        guard !typed.isEmpty else { return Array(options.prefix(100)) }
        let ranked = options.compactMap { option -> (option: Option, rank: Int)? in
            let label = option.label.lowercased()
            if label.hasPrefix(typed) { return (option, 0) }
            if label.split(whereSeparator: { " -_/".contains($0) }).contains(where: { $0.hasPrefix(typed) }) { return (option, 1) }
            return label.contains(typed) ? (option, 2) : nil
        }
        return Array((0...2).flatMap { rank in ranked.filter { $0.rank == rank }.map(\.option) }.prefix(100))
    }

    /// Under the fields, always as tall, so nothing moves: names, then values, or a month.
    private func list(_ options: [Option]) -> some View {
        Group {
            if !isNaming, type == .date || type == .datetime {
                MonthPicker(date: $date).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if options.isEmpty {
                Text(isNaming ? "No properties to suggest" : hasField ? "Nothing to suggest" : "")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                                OptionRow(label: option.label, symbol: option.symbol, count: option.count,
                                          isOn: !isNaming && option == picked, isHighlighted: index == highlighted) { take(option) }
                                    .frame(height: Self.rowHeight)
                                    .lightsWhenPointedAt(index, $highlighted)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: highlighted) { _, index in
                        if let index, options.indices.contains(index), !MenuPointer.isInUse { scroller.scrollTo(options[index].id) }
                    }
                }
            }
        }
        .frame(height: listHeight)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: Corners.panel(10, inset: 6, ofRows: true), style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Corners.panel(10, inset: 6, ofRows: true), style: .continuous))
    }

    private struct OptionRow: View {
        let label: String
        let symbol: String?
        let count: Int?
        let isOn: Bool
        let isHighlighted: Bool
        let action: () -> Void

        var body: some View {
            let isLit = isHighlighted
            Button(action: action) {
                HStack(spacing: 7) {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: 11)).frame(width: 16)
                            .foregroundStyle(isLit ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    }
                    Text(label).lineLimit(1)
                    if isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)) }
                    Spacer(minLength: 8)
                    if let count {
                        Text(count.formatted()).font(.callout).monospacedDigit()
                            .foregroundStyle(isLit ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                            .accessibilityLabel(count == 1 ? "1 note" : "\(count) notes")
                    }
                }
                .foregroundStyle(isLit ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity)
                .background(isLit ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: menuCorner(6), style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    // MARK: Adding it

    private func add() {
        guard canAdd else { return }
        let key = key, values: [String]
        switch type {
        case .date, .datetime: values = [PropertyDate.format(date, like: PropertyDate.Value(date: date, hasTime: type == .datetime))]
        case .checkbox: values = [isOn ? "true" : "false"]
        case .list, .tags, .aliases:
            addTyped() // One typed and not yet a pill counts.
            values = items
        case .text, .number:
            let value = kind?.type == .rating ? (stars == 0 ? "" : String(stars)) : picked?.value ?? written(typedValue)
            values = value.isEmpty ? [] : [value]
        }
        if knownType == nil { model.store.setPropertyType(type, forKey: key) }
        NotificationCenter.default.post(name: .pointSetProperty, object: nil,
                                        userInfo: ["key": key, "values": values, "isList": type.isList,
                                                   "noteID": model.selection ?? ""])
        dismiss()
    }
}
