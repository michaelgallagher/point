import AppKit
import EditorKit
import VaultKit

/// Every note's undo, kept while Point is open: a note shown again takes up its own where it
/// left off. A note open on both sides of a window (or in two) has one for each, so neither
/// undoes what was typed in the other.
@MainActor
final class UndoHistories {
    private struct Kept {
        let history: NoteHistory
        var pane: UUID
        /// Whether an editor has taken it up.
        @MainActor var hasShown: Bool { history.hasShown }
        /// Whether an editor is showing the note with it.
        @MainActor var isShowing: Bool { history.view?.window != nil }
    }

    /// The last used last.
    private var kept: [Note.ID: [Kept]] = [:]

    /// The undo for a note opening in a pane: the one it had there, or else one it had
    /// somewhere it no longer shows, or a new one.
    ///
    /// Whether it still shows somewhere is by what the window's sides hold, not by the editors
    /// there: a new one is made before it's in the window, and before the one it replaces goes.
    func history(for note: Note.ID, in pane: UUID, of model: VaultModel) -> NoteHistory {
        forgetUnused()
        var own = kept[note] ?? []
        func isFree(_ other: Kept) -> Bool {
            if let side = model.panes.first(where: { $0.id == other.pane }) { return side.tab.noteID != note }
            // Another window's side, or one of this window's that's closed.
            return other.history.view?.window.map { $0 === model.window } ?? true
        }
        let index = own.lastIndex { $0.pane == pane } ?? own.lastIndex(where: isFree)
        var used = index.map { own.remove(at: $0) } ?? Kept(history: NoteHistory(), pane: pane)
        used.pane = pane
        own.append(used)
        kept[note] = own
        return used.history
    }

    /// The undo of the note a pane is showing.
    func showing(_ note: Note.ID, in pane: UUID) -> NoteHistory? {
        kept[note]?.last { $0.pane == pane && $0.isShowing }?.history
    }

    /// A note renamed or moved keeps its undo.
    func renamed(from old: Note.ID, to new: Note.ID) {
        guard old != new, let moved = kept.removeValue(forKey: old) else { return }
        kept[new] = (kept[new] ?? []) + moved
    }

    /// Notes only looked at have nothing to keep.
    private func forgetUnused() {
        kept = kept.compactMapValues { own in
            // (One with no view yet has only just been given out.)
            let left = own.filter { $0.isShowing || !$0.history.isEmpty || !$0.hasShown }
            return left.isEmpty ? nil : left
        }
    }
}
