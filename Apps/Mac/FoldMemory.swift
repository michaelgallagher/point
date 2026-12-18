import EditorKit
import Foundation
import VaultKit

/// The headings and list items folded in each note, so a note opens folded as it was left, in
/// any tab or window and after quitting. Kept in the app's storage, one file a vault, not in the
/// notes, which stay plain Markdown. Folds follow a note renamed or moved, and go when it's
/// deleted.
@MainActor
final class FoldMemory {
    private let file: URL
    private var folds: [Note.ID: [FoldMark]]
    /// The notes with folds, the most recently changed last; past the limit the oldest go.
    private var order: [Note.ID]
    private static let limit = 1000

    init(vaultKey: String) {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Point/Folds/\(vaultKey).json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        folds = saved?.folds ?? [:]
        order = saved?.order.filter { saved?.folds[$0] != nil } ?? []
    }

    private struct Saved: Codable {
        var folds: [Note.ID: [FoldMark]]
        var order: [Note.ID]
    }

    func marks(for id: Note.ID) -> [FoldMark] { folds[id] ?? [] }

    /// What's folded in a note now; none forgets it.
    func keep(_ marks: [FoldMark], for id: Note.ID) {
        guard (folds[id] ?? []) != marks else { return }
        order.removeAll { $0 == id }
        if marks.isEmpty {
            folds[id] = nil
        } else {
            folds[id] = marks
            order.append(id)
            while order.count > Self.limit { folds[order.removeFirst()] = nil }
        }
        save()
    }

    func renamed(from id: Note.ID, to newID: Note.ID) {
        guard id != newID, let marks = folds.removeValue(forKey: id) else { return }
        folds[newID] = marks
        order = order.map { $0 == id ? newID : $0 }
        save()
    }

    /// Notes that are gone take their folds with them.
    func keepOnly(_ ids: Set<Note.ID>) {
        let kept = folds.filter { ids.contains($0.key) }
        guard kept.count != folds.count else { return }
        folds = kept
        order = order.filter { kept[$0] != nil }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Saved(folds: folds, order: order)).write(to: file, options: .atomic)
    }
}
