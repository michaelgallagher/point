import ClipKit
import EditorKit
import SwiftUI
import VaultKit

/// Settings, from home's top right: where the notes are, and how many, what home shows, how
/// note text is set, and forgetting what search has learned and earlier versions of notes.
struct SettingsScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsForget = false
    @State private var confirmsClearVersions = false

    var body: some View {
        NavigationStack {
            Form {
                VaultSettings()
                Section {
                    NavigationLink("Places on home") { HomePlacesEditor() }
                }
                TypographySettings(typography: $store.typography)
                ReaderFormatsSettings()
                Section {
                    Button("Forget what search has learned", role: .destructive) { confirmsForget = true }
                        .disabled(store.history.isEmpty)
                } footer: {
                    Text("Search puts the notes you open and pick most first. What it learns stays on this iPhone.")
                }
                Section {
                    Button("Clear earlier versions", role: .destructive) { confirmsClearVersions = true }
                } footer: {
                    Text("Each note’s menu has its earlier versions, kept on this iPhone (and in its backups), not in your notes. A note deleted for good takes its versions with it.")
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .confirmationDialog("Forget what search has learned?", isPresented: $confirmsForget, titleVisibility: .visible) {
                Button("Forget", role: .destructive) { store.forgetSearchHistory() }
            } message: {
                Text("Your notes aren’t changed.")
            }
            .confirmationDialog("Clear earlier versions?", isPresented: $confirmsClearVersions, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { store.clearVersions() }
            } message: {
                Text("Every note’s earlier versions are deleted from this iPhone. Your notes aren’t changed.")
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Which vault the notes are in: Point's own folder on the phone, or one chosen in Files (the
/// Obsidian vault in iCloud Drive), and how many of its notes are here.
private struct VaultSettings: View {
    @EnvironmentObject private var store: PhoneStore
    @EnvironmentObject private var vault: VaultChoice
    @State private var choosing = false
    @State private var problem: String?

    var body: some View {
        Section {
            LabeledContent("Vault", value: vault.name)
            LabeledContent("Notes", value: "\(store.notes.count)")
            LabeledContent("Folders", value: "\(store.folders.count)")
            if store.downloadingCount > 0 {
                LabeledContent("Still downloading", value: "\(store.downloadingCount)")
            }
            Button(vault.isOwnFolder ? "Choose vault…" : "Choose another vault…") { choosing = true }
            if !vault.isOwnFolder {
                Button("Use Point’s own folder") { vault.useOwnFolder() }
            }
        } header: {
            Text("Vault")
        } footer: {
            Text(vault.isOwnFolder
                 ? "Notes are kept in Point’s folder on this iPhone, which the Files app shows. They don’t sync. Choose your vault in iCloud Drive to use the same notes as your Mac."
                 : "Changes from your other devices show up as iCloud brings them. Notes not on this iPhone yet are downloaded.")
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do {
                try vault.choose(result.get())
            } catch {
                problem = error.localizedDescription
            }
        }
        .alert("Couldn’t use that folder", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }
}

/// How note text is set, as on the Mac: the body's size and line height, and each heading's
/// size, weight and slant, each shown in its own style. Sizes are at the iPhone's standard text
/// size; a larger one scales them all.
private struct TypographySettings: View {
    @Binding var typography: Typography

    var body: some View {
        Section("Text") {
            Stepper(value: $typography.bodySize, in: 12...28, step: 1) {
                LabeledContent("Size", value: "\(Int(typography.bodySize)) pt")
            }
            Stepper(value: $typography.lineHeight, in: 1...2.2, step: 0.05) {
                LabeledContent("Line height", value: typography.lineHeight.formatted(.number.precision(.fractionLength(2))))
            }
            Text("The quick brown fox jumps over the lazy dog, and the line after it shows the spacing between lines of a paragraph.")
                .font(.system(size: typography.bodySize))
                .lineSpacing(typography.bodySize * (typography.lineHeight - 1))
                .foregroundStyle(.secondary)
        }
        Section("Headings") {
            ForEach(0..<6, id: \.self) { index in
                NavigationLink {
                    HeadingSettings(typography: $typography, index: index)
                } label: {
                    LabeledContent {
                        Text("\(Int(points(index).rounded())) pt")
                    } label: {
                        Text("Heading \(index + 1)")
                            .font(font(for: index))
                            .lineLimit(1)
                    }
                }
            }
        }
        Section {
            Button("Restore defaults") { typography = PhoneTextView.standardTypography }
                .disabled(typography == PhoneTextView.standardTypography)
        }
    }

    private func points(_ index: Int) -> Double { typography.headings[index].size * typography.bodySize }

    private func font(for index: Int) -> Font {
        let style = typography.headings[index]
        let font = Font.system(size: min(points(index), 30), weight: style.weight.font)
        return style.italic ? font.italic() : font
    }
}

/// One heading's size, weight and slant.
private struct HeadingSettings: View {
    @Binding var typography: Typography
    let index: Int

    var body: some View {
        let style = typography.headings[index]
        Form {
            Section {
                Text("Heading \(index + 1)")
                    .font(.system(size: min(points, 34), weight: style.weight.font))
                    .italic(style.italic)
                    .lineLimit(1)
                    .listRowBackground(Color.clear)
            }
            Section {
                Stepper(value: Binding(get: { points }, set: { setPoints($0) }), in: 8...60, step: 1) {
                    LabeledContent("Size", value: "\(Int(points.rounded())) pt")
                }
                Picker("Weight", selection: $typography.headings[index].weight) {
                    ForEach(Typography.Weight.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                Toggle("Italic", isOn: $typography.headings[index].italic)
            }
        }
        .navigationTitle("Heading \(index + 1)")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Its size in points, at the body size chosen.
    private var points: Double { typography.headings[index].size * typography.bodySize }

    private func setPoints(_ points: Double) {
        typography.headings[index].size = min(max(points.rounded(), 8), 60) / typography.bodySize
    }
}

private extension Typography.Weight {
    var font: Font.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        }
    }
}

/// Which formats of clip open in reader mode (Article, at first). The others open for editing,
/// with Read at the top.
private struct ReaderFormatsSettings: View {
    @EnvironmentObject private var store: PhoneStore
    @AppStorage(ReaderFormats.key) private var stored = ReaderFormats.defaultValue
    @State private var choices = ReaderFormats.offered

    var body: some View {
        Section {
            ForEach(choices, id: \.self) { format in
                Toggle(format, isOn: Binding(get: { ReaderFormats.parse(stored).contains(format.lowercased()) },
                                             set: { stored = ReaderFormats.setting(format, on: $0, in: stored) }))
            }
        } header: {
            Text("Open in reader mode")
        } footer: {
            Text("Clips of these formats open for reading. Others open for editing, with Read at the top.")
        }
        .task { choices = ReaderFormats.choices(inVault: await store.clipFormats()) }
    }
}
