import EditorKit
import SwiftUI
import VaultKit

/// Notes as they were before they changed here (`NoteVersions`), kept on this Mac, outside the
/// vault, as the iPhone keeps its own. All its reading and writing is done in turn, away from
/// the main thread, so keeping one never holds up typing.
final class VersionKeeper: Sendable {
    private let versions: NoteVersions
    private let queue = DispatchQueue(label: "org.mikegallagher.point.versions", qos: .utility)

    init(vaultKey: String) {
        let storage = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Point/Versions", isDirectory: true)
        versions = NoteVersions(storage: storage, vaultKey: vaultKey)
    }

    func keep(_ text: String, for note: Note.ID) {
        // Nothing written, nothing to go back to.
        guard text.contains(where: { !$0.isWhitespace }) else { return }
        let now = Date()
        queue.async { [versions] in
            do { try versions.keep(text, for: note, at: now) } catch {
                PointLog.problem("couldn't keep a version of \(note): \(error.localizedDescription)")
            }
        }
    }

    func all(for note: Note.ID) async -> [NoteVersions.Version] {
        await withCheckedContinuation { done in
            queue.async(qos: .userInitiated) { [versions] in done.resume(returning: versions.versions(for: note)) }
        }
    }

    func move(from old: Note.ID, to new: Note.ID) { queue.async { [versions] in versions.move(from: old, to: new) } }
    func removeAll() { queue.async { [versions] in versions.removeAll() } }

    /// Keeps versions only of these notes, and of those in the vault's trash, which can be put back.
    func keepOnly(_ notes: Set<Note.ID>, trashIn root: URL, records: [String: VaultTrash.Record]) {
        queue.async { [versions] in
            let trashed = VaultTrash.items(in: root, records: records).map { item in
                guard let folder = item.folder, !folder.isEmpty else { return item.name }
                return folder + "/" + item.name
            }
            versions.keepOnly(notes.union(trashed))
        }
    }
}

/// A note as it was before it changed here: when, newest first, each with the first line that
/// differs from the note now; and the whole of the one chosen, to put back.
struct EarlierVersionsSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let note: Note
    @State private var versions: [NoteVersions.Version]?
    @State private var chosen: NoteVersions.Version.ID?
    @State private var now = ""

    private var version: NoteVersions.Version? { versions?.first { $0.id == chosen } }

    var body: some View {
        VStack(spacing: 0) {
            Text("Earlier versions of “\(note.title)”")
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            Divider()
            if let versions, versions.isEmpty {
                ContentUnavailableView("No earlier versions", systemImage: "clock.arrow.circlepath",
                                       description: Text("A note is kept as it was each time you start changing it here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    List(versions ?? [], selection: $chosen) { version in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.when(version.kept))
                            Text(NoteVersions.difference(of: version.text, from: now))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 3)
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .frame(width: 230)
                    Divider()
                    ScrollView {
                        Text(version?.text ?? "")
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(20)
                    }
                    .id(chosen)
                    .background(Color(nsColor: .pointPage))
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Close", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Restore") {
                    guard let version else { return }
                    dismiss()
                    EditorSession.editing(note.id)?.restore(version)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(version == nil || version?.text == now)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 760, height: 520)
        .task {
            now = EditorSession.editing(note.id)?.text ?? (try? NoteReader.read(note)) ?? ""
            versions = await model.store.versions?.all(for: note.id) ?? []
            chosen = versions?.first?.id
        }
    }

    /// "Today at 10:43", "Yesterday at 09:12", "2 November 2026 at 18:30".
    private static func when(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}
