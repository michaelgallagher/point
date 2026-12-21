import AppKit
import IndexKit
import SwiftUI
import VaultKit

// MARK: Picking an icon

/// Every SF Symbol, to pick a collection's icon from: a few suggested first, then the system's
/// categories (as the SF Symbols app has them), or any by searching their names.
struct SymbolPicker: View {
    @Binding var symbol: String
    @State private var search = ""
    @State private var category = "suggested"

    /// Things notes are about: shown first.
    static let suggested = [
        "square.stack", "star", "bolt", "flag", "bookmark", "pin", "tray", "archivebox",
        "briefcase", "building.2", "cross.case", "person.2", "person.crop.circle", "bubble.left.and.bubble.right", "calendar", "clock",
        "pencil.and.outline", "doc.text", "newspaper", "book.closed", "books.vertical", "film", "music.note", "photo",
        "lightbulb", "sparkles", "graduationcap", "hammer", "paintbrush", "chart.bar", "checklist", "list.bullet",
        "house", "fork.knife", "cart", "airplane", "leaf", "heart", "figure.walk", "gamecontroller",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Search symbols", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity)
                Picker("Category", selection: $category) {
                    Text("Suggested").tag("suggested")
                    Text("All").tag("all")
                    Divider()
                    ForEach(SymbolCatalog.shared.categories, id: \.key) { category in
                        Label(category.name, systemImage: category.icon).tag(category.key)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!search.isEmpty)
            }
            ScrollView {
                // As wide as the rows above it, however wide that is: 10 to a row, each as wide as fits.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 26), spacing: 2), count: 10), spacing: 4) {
                    ForEach(shown, id: \.self) { name in
                        Button { symbol = name } label: {
                            Image(systemName: name)
                                .font(.system(size: 15))
                                .frame(maxWidth: .infinity, minHeight: 28)
                                .background(RoundedRectangle(cornerRadius: 6).fill(symbol == name ? Color.accentColor.opacity(0.25) : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(name)
                    }
                }
                .padding(4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
            Text(shown.isEmpty ? "No symbols match." : symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var shown: [String] {
        let catalog = SymbolCatalog.shared
        let words = search.lowercased().split(separator: " ").map(String.init)
        if !words.isEmpty {
            return catalog.names.filter { name in words.allSatisfy { name.contains($0) } }
        }
        switch category {
        case "suggested": return Self.suggested
        case "all": return catalog.names
        default: return catalog.names(in: category)
        }
    }
}

/// The SF Symbols this Mac has, in the SF Symbols app's order, and their categories: read
/// once from the system's own lists. Without them, only the suggested few.
final class SymbolCatalog: Sendable {
    static let shared = SymbolCatalog()

    let names: [String]
    let categories: [(key: String, name: String, icon: String)]
    private let byCategory: [String: [String]]

    func names(in category: String) -> [String] { byCategory[category] ?? [] }

    /// Language versions of a symbol (`character.ar`): left out, as the plain one is there.
    private static let scripts: Set<String> = ["ar", "he", "hi", "ja", "ko", "th", "zh", "zh.traditional", "rtl", "bn", "gu", "kn", "ml",
                                               "mr", "or", "pa", "ta", "te", "km", "my", "el", "ru", "sat", "mni", "ur", "fa", "sa", "si",
                                               "lo", "dv", "uz", "ckb", "ug", "ps", "sd", "ks", "mai", "bo", "dz", "ne", "pt", "lv", "lt", "sr", "kk", "ky", "tg", "tt", "bg", "mn"]

    private init() {
        let folder = URL(fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")
        func plist(_ name: String) -> Any? {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil)
        }
        let ordered = (plist("symbol_order.plist") as? [String]) ?? SymbolPicker.suggested
        let names = ordered.filter { name in
            guard let last = name.split(separator: ".").last.map(String.init) else { return false }
            return !Self.scripts.contains(last)
        }
        self.names = names
        let known = Set(names)
        var byCategory: [String: [String]] = [:]
        for (name, keys) in (plist("symbol_categories.plist") as? [String: [String]]) ?? [:] where known.contains(name) {
            for key in keys { byCategory[key, default: []].append(name) }
        }
        let order = Dictionary(names.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        self.byCategory = byCategory.mapValues { $0.sorted { order[$0, default: 0] < order[$1, default: 0] } }
        let listed = (plist("categories.plist") as? [[String: String]]) ?? []
        categories = listed.compactMap { entry in
            guard let key = entry["key"], let icon = entry["icon"], !["all", "whatsnew", "variable", "multicolor"].contains(key),
                  byCategory[key] != nil else { return nil }
            return (key, Self.categoryNames[key] ?? key.capitalized, icon)
        }
    }

    private static let categoryNames = [
        "draw": "Draw", "communication": "Communication", "weather": "Weather", "maps": "Maps", "objectsandtools": "Objects and tools",
        "devices": "Devices", "cameraandphotos": "Camera and photos", "gaming": "Gaming", "connectivity": "Connectivity",
        "transportation": "Transportation", "automotive": "Automotive", "accessibility": "Accessibility", "privacyandsecurity": "Privacy and security",
        "human": "Human", "home": "Home", "fitness": "Fitness", "nature": "Nature", "editing": "Editing", "textformatting": "Text formatting",
        "media": "Media", "keyboard": "Keyboard", "commerce": "Commerce", "time": "Time", "health": "Health", "shapes": "Shapes",
        "arrows": "Arrows", "indices": "Indices", "math": "Maths",
    ]
}

// MARK: Naming a collection

/// A collection's name and icon: for a new one (found by hand, until it's given conditions),
/// or to change them.
struct CollectionSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let collection: VaultCollections.Collection?
    @State private var name = ""
    @State private var icon = SidebarPlace.collection("").symbol

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(collection == nil ? "New collection" : "Collection")
                .font(.headline)
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .frame(width: 24)
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
            }
            SymbolPicker(symbol: $icon)
            if collection == nil {
                Text("Add notes to it by hand, or give it conditions afterwards (right-click it, or in Settings).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(collection == nil ? "Create" : "OK", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            name = collection?.name ?? ""
            icon = collection?.icon ?? icon
        }
    }

    private func save() {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let collection {
            model.store.changeCollection(collection.id) { $0.name = name; $0.icon = icon }
        } else {
            let made = model.store.makeCollection(named: name, icon: icon)
            if let made { model.browse(.collection(made)) }
        }
        dismiss()
    }
}

// MARK: Settings › Collections

/// The vault's collections: in order (drag to reorder), each with its name, icon, what it
/// finds, its order, and how far back it goes before older notes fold away.
struct CollectionsSettings: View {
    @EnvironmentObject private var store: VaultStore
    @State private var selection: String?
    @State private var name = ""
    @State private var choosingIcon = false
    @State private var editingConditions = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        Form {
            Section {
                List(selection: $selection) {
                    ForEach(store.vaultCollections.collections) { collection in
                        Label(collection.name, systemImage: store.collectionSymbol(collection.id))
                            .tag(collection.id)
                    }
                    .onMove { from, to in
                        store.changeCollections("Couldn’t move the collection") { collections in
                            collections.collections.move(fromOffsets: from, toOffset: to)
                            return true
                        }
                    }
                }
                .frame(height: 200)
                HStack(spacing: 8) {
                    Button { selection = store.makeCollection(named: "New collection", icon: nil) } label: { Image(systemName: "plus") }
                        .help("New collection")
                    Button {
                        if let selection { remove(selection) }
                    } label: { Image(systemName: "minus") }
                        .disabled(selection == nil)
                        .help("Remove the collection")
                    Spacer()
                    Text("Drag to change their order in the sidebar.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Collections")
            } footer: {
                Text("Kept with the vault, in \(VaultCollections.path), so they’re the same on every device.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let id = selection, let collection = store.collection(id) {
                Section(collection.name) {
                    LabeledContent("Name") {
                        TextField("Name", text: $name)
                            .labelsHidden()
                            .focused($nameFocused)
                            .onSubmit { rename(id) }
                    }
                    LabeledContent("Icon") {
                        Button {
                            choosingIcon = true
                        } label: {
                            Image(systemName: store.collectionSymbol(id))
                                .frame(width: 24)
                        }
                        .popover(isPresented: $choosingIcon, arrowEdge: .trailing) {
                            SymbolPicker(symbol: Binding(get: { store.collectionSymbol(id) },
                                                         set: { new in store.changeCollection(id) { $0.icon = new } }))
                                .padding(12)
                                .frame(width: 400)
                        }
                    }
                    LabeledContent("Finds") {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(Self.finds(collection))
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(.secondary)
                            Button("Edit Conditions…") { editingConditions = true }
                        }
                    }
                    Picker("Order", selection: Binding(get: { Self.order(of: collection) }, set: { new in
                        store.changeCollection(id) { $0.sort = new.isEmpty ? nil : [new] }
                    })) {
                        Text("Date edited, newest first").tag("")
                        Text("Date created, newest first").tag("date created descending")
                        Text("Title, A to Z").tag("title")
                        if !Self.orders.contains(Self.order(of: collection)) {
                            Text(Self.order(of: collection)).tag(Self.order(of: collection))
                        }
                    }
                    Picker("Fold older notes", selection: Binding(get: { collection.recent ?? "" }, set: { new in
                        store.changeCollection(id) { $0.recent = new.isEmpty ? nil : new }
                    })) {
                        Text("Never").tag("")
                        Text("After 1 month").tag("1 month")
                        Text("After 3 months").tag("3 months")
                        Text("After 6 months").tag("6 months")
                        Text("After 1 year").tag("1 year")
                        if let recent = collection.recent, !["1 month", "3 months", "6 months", "1 year", "all"].contains(recent) {
                            Text("After \(recent)").tag(recent)
                        }
                    }
                }
                .sheet(isPresented: $editingConditions) {
                    ListFiltersSheet(store: store, list: collection.list) { changed in
                        editingConditions = false
                        guard let changed else { return }
                        store.changeCollection(id) { $0.list = changed }
                    }
                }
            }
        }
        .onAppear { selection = selection ?? store.vaultCollections.collections.first?.id; loadName() }
        .onChange(of: selection) { _ in loadName() }
        .onChange(of: nameFocused) { focused in
            if !focused, let selection { rename(selection) }
        }
    }

    private static let orders = ["", "date created descending", "title"]

    private static func order(of collection: VaultCollections.Collection) -> String {
        guard let sort = collection.sort, !sort.isEmpty else { return "" }
        let written = sort.joined(separator: ", ")
        return written == "date edited descending" ? "" : written
    }

    /// What it finds, in words: its conditions, and how many it has by hand.
    static func finds(_ collection: VaultCollections.Collection) -> String {
        var parts: [String] = []
        let conditions = (collection.where ?? []) + (collection.tags ?? []).map { "tag is #" + $0 } + (collection.from ?? []).map { "in " + $0 }
        if !conditions.isEmpty {
            parts.append(conditions.joined(separator: collection.match == "any" ? ", or " : ", and "))
        }
        if let picked = collection.notes, !picked.isEmpty {
            parts.append(picked.count == 1 ? "1 note added by hand" : "\(picked.count) notes added by hand")
        }
        return parts.isEmpty ? "Nothing yet" : parts.joined(separator: "; ")
    }

    private func loadName() {
        name = selection.flatMap(store.collection)?.name ?? ""
    }

    private func rename(_ id: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return loadName() }
        store.changeCollection(id) { $0.name = trimmed }
    }

    private func remove(_ id: String) {
        let alert = NSAlert()
        alert.messageText = "Remove “\(store.collectionTitle(id))”?"
        alert.informativeText = "Its notes stay as they are. Notes added to it by hand won’t be in it any more."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.changeCollections("Couldn’t remove the collection") { collections in
            collections.collections.removeAll { $0.id == id }
            return true
        }
        selection = store.vaultCollections.collections.first?.id
    }
}
