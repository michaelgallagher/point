import SwiftUI
import VaultKit

/// A note marked complete, or incomplete, to put back as it was.
struct CompletedMark {
    /// Where it is now.
    var id: Note.ID
    /// The property that says it's been read.
    let property: String
    let before: String
    let after: String
    /// The folder it was filed from, if it was.
    var filedFrom: String?
    /// Where the reader was in it.
    var place: (() -> Void)?
    /// The open note it was marked in, if it was: while it shows, that puts it back.
    weak var session: NoteSession?

    /// The note, as it is now, without the mark.
    func undone(_ text: String) -> String {
        text == after ? before : NoteKinds.markingUnread(text, property: property)
    }

    /// For one marked incomplete: the note, as it is now, with the date it had.
    func completed(_ text: String) -> String {
        if text == after { return before }
        let date = Frontmatter.parse(before)?.properties.first { $0.key.caseInsensitiveCompare(property) == .orderedSame }?.values.first
        return date.map { NoteKinds.markingRead(text, property: property, on: $0) } ?? text
    }
}

/// Takes the shake for undoing what's done to a note as a whole, rather than to its text. iOS asks
/// whatever has the keyboard what there is to undo, and with nothing being written that's nothing:
/// this stands in for it, with the store's own history. Writing takes the keyboard back, and a
/// shake undoes typing, as ever.
struct ShakeToUndo: UIViewRepresentable {
    let store: PhoneStore

    func makeUIView(context: Context) -> ShakeView {
        let view = ShakeView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.marks = store.marks
        store.shakeView = view
        return view
    }

    func updateUIView(_ view: ShakeView, context: Context) {
        view.marks = store.marks
        store.shakeView = view
    }
}

final class ShakeView: UIView {
    var marks: UndoManager?
    override var undoManager: UndoManager? { marks }
    override var canBecomeFirstResponder: Bool { marks?.canUndo == true || marks?.canRedo == true }

    /// Ready for a shake: now, and once a menu it was chosen from has gone, which gives the
    /// keyboard back to what had it.
    func listen() {
        becomeFirstResponder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, !isFirstResponder else { return }
            becomeFirstResponder()
        }
    }
}
