import AppKit
import IndexKit
import SwiftUI
import VaultKit

// MARK: Picking an icon

/// Every SF Symbol, to pick a folder's or saved filter's icon from: a few suggested first, then the system's
/// categories (as the SF Symbols app has them), or any by searching their names.
struct SymbolPicker: View {
    @Binding var symbol: String
    @State private var search = ""
    @State private var category = "suggested"

    /// Things notes are about: shown first.
    static let suggested = [
        "folder", "line.3.horizontal.decrease.circle", "star", "bolt", "flag", "bookmark", "pin", "tray", "archivebox",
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

// MARK: A saved filter

/// A saved filter's name, icon and where it's listed: for a new one, or to change them.
struct SavedFilterSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    /// Nil for a new one, of `terms` in `folder` ("" for every note).
    let saved: SidebarSettings.SavedFilter?
    let folder: String
    let terms: [String]
    @State private var name = ""
    @State private var icon = SidebarPlace.saved("").symbol
    @State private var atTop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(saved == nil ? "Save filter" : "Filter")
                .font(.headline)
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .frame(width: 24)
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
            }
            // A folder's can be listed in it or at the top; one of every note, only at the top.
            if !folder.isEmpty {
                Picker("In", selection: $atTop) {
                    Text(FolderTree.name(of: folder)).tag(false)
                    Text("Top of the sidebar").tag(true)
                }
                .fixedSize()
            }
            SymbolPicker(symbol: $icon)
            Text((folder.isEmpty ? "All notes" : "Notes in " + FolderTree.name(of: folder)) + " with "
                 + terms.map { FilterText.label(of: $0) }.formatted(.list(type: .and)))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(saved == nil ? "Save" : "OK", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            name = saved?.name ?? VaultModel.suggestedName(for: terms)
            icon = saved?.icon ?? icon
            atTop = saved?.atTop ?? false
        }
    }

    private func save() {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let icon = icon == SidebarPlace.saved("").symbol ? nil : icon
        if let saved {
            model.store.changeSidebar("Couldn’t change the filter") { settings in
                guard let index = settings.filters.firstIndex(where: { $0.id == saved.id }) else { return }
                settings.filters[index].name = name
                settings.filters[index].icon = icon
                settings.filters[index].atTop = atTop && !folder.isEmpty ? true : nil
            }
        } else {
            model.saveFilter(named: name, icon: icon, folder: folder, atTop: atTop && !folder.isEmpty, terms: terms)
        }
        dismiss()
    }
}

// MARK: A folder's icon

struct FolderIconSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let folder: String
    @State private var icon = SidebarPlace.folder("").symbol

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(FolderTree.name(of: folder), systemImage: icon)
                .font(.headline)
            SymbolPicker(symbol: $icon)
            HStack {
                Button("Use folder icon") { icon = SidebarPlace.folder("").symbol }
                    .disabled(icon == SidebarPlace.folder("").symbol)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("OK") {
                    let chosen = icon == SidebarPlace.folder("").symbol ? nil : icon
                    model.store.changeSidebar("Couldn’t change the folder’s icon") { $0.setLook(of: folder) { $0.icon = chosen } }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { icon = model.store.sidebar.folders[folder]?.icon ?? icon }
    }
}
