#if canImport(AppKit)
import AppKit

/// One note's undo and redo: what was typed in it, as changes to its text, not tied to the view
/// it was typed in. So it lasts while the note is out of sight (each switch builds a new view),
/// and one note's undo never touches another's.
///
/// It keeps its own copy of the text, and records each change by comparing with it as the text
/// storage reports an edit. A change made outside Point is worked into the steps rather than
/// becoming one: they move with the text around it, and only those it wrote over (and any
/// before them) go.
///
/// An `UndoManager`, so everything that asks a text view for one gets this; the steps are its
/// own, and nothing is registered with it.
@MainActor
public final class NoteHistory: UndoManager {
    struct Change: Equatable {
        var location: Int
        var old: String
        var new: String
        var oldLength: Int { (old as NSString).length }
        var newLength: Int { (new as NSString).length }
    }

    private struct Step {
        var changes: [Change] = []
        var before: NSRange
        var after: NSRange
        var name = ""
        /// Where the next letter typed carries this step on, rather than starting another.
        var typingEnd: Int?
        /// Where the next deletion does.
        var deletingAt: Int?
    }

    private enum Mode { case editing, outside, applying }

    /// The view the note shows in, which undoing changes. Nil while it isn't showing.
    public internal(set) weak var view: MarkdownTextView?
    public private(set) var hasShown = false
    /// Told of text that's about to go beyond undo's reach, or a lot of it at once: the whole
    /// note as it was with it, to keep as an earlier version.
    public var onLoss: ((String) -> Void)?

    private var undos: [Step] = []
    private var redos: [Step] = []
    private let text = NSMutableString()
    private var mode = Mode.editing
    private var goingBack = false, goingForward = false
    /// Whether the last step takes in the next change whatever it is: the same event's, or the
    /// same group's.
    private var isOpen = false
    private var depth = 0
    private var joinsLast = false
    /// Typed (or deleted) by hand, so it may carry on the step before.
    var isTyping = false
    /// Changing text an input method is still composing.
    var isComposing = false

    /// Steps kept for a note, the oldest going first.
    private static let limit = 2_000
    /// How many letters have to go, in whole words, to be worth keeping a version for.
    static let lossWorthKeeping = 200

    public override init() { super.init() }

    /// Whether there's anything to undo or redo.
    public var isEmpty: Bool { undos.isEmpty && redos.isEmpty }

    // MARK: Recording

    /// Starts afresh with this text.
    func start(with string: String) {
        undos = []
        redos = []
        isOpen = false
        text.setString(string)
    }

    /// The note shown again, in `view`: whatever changed in it meanwhile was changed elsewhere.
    func show(in view: MarkdownTextView) {
        self.view = view
        hasShown = true
        isOpen = false
        let now = view.string as NSString
        guard !text.isEqual(to: now as String) else { return }
        let change = Self.trimmed(Change(location: 0, old: text as String, new: now as String))
        text.setString(now as String)
        rebase(over: change)
    }

    /// The text storage changed: `range` is what's there now, `delta` how much longer it is.
    func storageChanged(_ storage: NSString, range: NSRange, delta: Int) {
        let was = NSRange(location: range.location, length: range.length - delta)
        guard was.length >= 0, NSMaxRange(was) <= text.length else { return text.setString(storage as String) }
        let change = Self.trimmed(Change(location: range.location, old: text.substring(with: was), new: storage.substring(with: range)))
        guard !change.old.isEmpty || !change.new.isEmpty else { return }
        if mode == .editing { record(change) }
        text.replaceCharacters(in: was, with: storage.substring(with: range))
        if mode == .outside { rebase(over: change) }
    }

    /// Changes made in `body` came from outside Point.
    func outside(_ body: () -> Void) {
        mode = .outside
        body()
        mode = .editing
    }

    /// Changes made in `body` belong with the step before, and are undone with it.
    public func joiningLastStep(_ body: () -> Void) {
        joinsLast = true
        body()
        joinsLast = false
    }

    private func record(_ change: Change) {
        if !redos.isEmpty {
            keepIfLost(redone(), over: text as String, size: redos.reduce(0) { $0 + $1.changes.reduce(0) { $0 + $1.oldLength + $1.newLength } })
            redos = []
        }
        if !isTidying { keepIfLost(text as String, over: change.new, comparing: change.old, size: change.oldLength) }

        let insertion = change.old.isEmpty, deletion = change.new.isEmpty
        let end = change.location + change.newLength
        let last = undos.last
        let carriesOn = isTyping && (insertion && last?.typingEnd == change.location
                                     || deletion && last?.deletingAt.map { $0 == change.location + change.oldLength || $0 == change.location } == true)
        if last != nil, isOpen || joinsLast || isComposing || carriesOn {
            var step = undos.removeLast()
            step.changes.append(change)
            // (The date a note was changed, stamped above what's being typed, moves it along.)
            if !isTyping || !(insertion || deletion) {
                func moved(_ at: Int) -> Int { at >= change.location + change.oldLength ? at + change.newLength - change.oldLength : at }
                step.typingEnd = step.typingEnd.map(moved)
                step.deletingAt = step.deletingAt.map(moved)
                step.after.location = moved(step.after.location)
            } else {
                step.typingEnd = insertion ? end : nil
                step.deletingAt = deletion ? change.location : nil
                step.after = NSRange(location: end, length: 0)
            }
            undos.append(step)
        } else {
            undos.append(Step(changes: [change], before: view?.selectedRange() ?? NSRange(location: change.location, length: 0),
                              after: NSRange(location: end, length: 0),
                              typingEnd: isTyping && !deletion ? end : nil, deletingAt: isTyping && deletion ? change.location : nil))
            if undos.count > Self.limit { undos.removeFirst() }
        }
        // A line is a step: Return ends the typing before it.
        if change.new.last?.isNewline == true { undos[undos.count - 1].typingEnd = nil }
        open()
    }

    /// Everything else done in this event is part of the same step.
    private func open() {
        guard !isOpen else { return }
        isOpen = true
        guard groupsByEvent else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, depth == 0 else { return }
            isOpen = false
        }
    }

    /// Where an edit left the selection, for redoing it, and for typing on from there.
    func selected(_ range: NSRange) {
        guard mode == .editing, isOpen, !undos.isEmpty else { return }
        undos[undos.count - 1].after = range
        if undos[undos.count - 1].typingEnd != nil { undos[undos.count - 1].typingEnd = range.length == 0 ? range.location : nil }
    }

    /// What's typed next is a step of its own.
    func breakTyping() {
        guard !undos.isEmpty else { return }
        undos[undos.count - 1].typingEnd = nil
        undos[undos.count - 1].deletingAt = nil
    }

    // MARK: Changes made elsewhere

    /// Works a change made outside Point into the steps, each moved to where its text is now.
    private func rebase(over change: Change) {
        isOpen = false
        /// The steps, last first, moved, up to the first whose text the change reached.
        func rebased(_ steps: [Step], undoing: Bool) -> [Step] {
            var kept: [Step] = []
            var start = change.location
            let length = change.oldLength, delta = change.newLength - change.oldLength
            for step in steps.reversed() {
                var step = step
                step.typingEnd = nil
                step.deletingAt = nil
                for index in undoing ? Array(step.changes.indices.reversed()) : Array(step.changes.indices) {
                    let own = step.changes[index]
                    // What it changed, as it is on this side of it, and on the far side.
                    let here = undoing ? own.newLength : own.oldLength, there = undoing ? own.oldLength : own.newLength
                    // Put in just where it was: lines added below leave it on its own line.
                    let isBelow = length == 0 && here == 0 && start == own.location && change.new.first?.isNewline == true
                    if start + length <= own.location, !isBelow {
                        step.changes[index].location += delta
                    } else if start >= own.location + here {
                        start += there - here
                    } else {
                        return kept.reversed()
                    }
                }
                if step.before.location >= start + length { step.before.location += delta }
                if step.after.location >= start + length { step.after.location += delta }
                kept.append(step)
            }
            return kept.reversed()
        }
        undos = rebased(undos, undoing: true)
        redos = rebased(redos, undoing: false)
    }

    // MARK: What's lost

    /// Set while a table's written out neatly, which loses nothing.
    var isTidying = false

    /// The text with everything undone put back.
    private func redone() -> String {
        let result = NSMutableString(string: text)
        for step in redos.reversed() {
            for change in step.changes {
                let range = NSRange(location: change.location, length: change.oldLength)
                guard NSMaxRange(range) <= result.length else { return result as String }
                result.replaceCharacters(in: range, with: change.new)
            }
        }
        return result as String
    }

    private func keepIfLost(_ whole: String, over new: String, comparing old: String? = nil, size: Int) {
        guard let onLoss, size >= Self.lossWorthKeeping, Self.lost(from: old ?? whole, in: new) >= Self.lossWorthKeeping else { return }
        onLoss(whole)
    }

    /// How many letters of `old` are in words `new` doesn't have (so putting a style on a page,
    /// or making it a list, loses none).
    static func lost(from old: String, in new: String) -> Int {
        func words(_ string: String) -> [Substring] { string.split { !$0.isLetter && !$0.isNumber } }
        var left: [Substring: Int] = [:]
        for word in words(new) { left[word, default: 0] += 1 }
        return words(old).reduce(0) { lost, word in
            if let count = left[word], count > 0 {
                left[word] = count - 1
                return lost
            }
            return lost + word.count
        }
    }

    /// A change without what's the same at either end of it.
    private static func trimmed(_ change: Change) -> Change {
        let old = change.old as NSString, new = change.new as NSString
        guard old.length > 0, new.length > 0 else { return change }
        var start = 0, end = 0
        while start < old.length, start < new.length, old.character(at: start) == new.character(at: start) { start += 1 }
        while end < old.length - start, end < new.length - start,
              old.character(at: old.length - 1 - end) == new.character(at: new.length - 1 - end) { end += 1 }
        // Not through the middle of an emoji, half of which isn't text.
        if start > 0, UTF16.isLeadSurrogate(old.character(at: start - 1)) { start -= 1 }
        if end > 0, UTF16.isTrailSurrogate(old.character(at: old.length - end)) { end -= 1 }
        return Change(location: change.location + start,
                      old: old.substring(with: NSRange(location: start, length: old.length - start - end)),
                      new: new.substring(with: NSRange(location: start, length: new.length - start - end)))
    }

    // MARK: As an undo manager

    public override var canUndo: Bool { view != nil && !undos.isEmpty }
    public override var canRedo: Bool { view != nil && !redos.isEmpty }
    public override var isUndoing: Bool { goingBack }
    public override var isRedoing: Bool { goingForward }
    public override var undoActionName: String { undos.last?.name ?? "" }
    public override var redoActionName: String { redos.last?.name ?? "" }

    public override func setActionName(_ actionName: String) {
        guard !undos.isEmpty, mode == .editing else { return }
        undos[undos.count - 1].name = actionName
    }

    public override func beginUndoGrouping() {
        if depth == 0, !groupsByEvent { isOpen = false }
        depth += 1
    }

    public override func endUndoGrouping() {
        depth = max(0, depth - 1)
        guard depth == 0 else { return }
        breakTyping()
        if !groupsByEvent { isOpen = false; return }
        // Begun in this event or an earlier one: over at the end of this one.
        DispatchQueue.main.async { [weak self] in
            guard let self, depth == 0 else { return }
            isOpen = false
        }
    }

    public override func undo() {
        guard let view, let step = undos.popLast() else { return }
        goingBack = true
        apply(step.changes.reversed().map { Change(location: $0.location, old: $0.new, new: $0.old) }, selecting: step.before, in: view)
        goingBack = false
        redos.append(step)
    }

    public override func redo() {
        guard let view, let step = redos.popLast() else { return }
        goingForward = true
        apply(step.changes, selecting: step.after, in: view)
        goingForward = false
        undos.append(step)
        breakTyping()
    }

    public override func removeAllActions() {
        undos = []
        redos = []
        isOpen = false
    }

    // Nothing else's steps are taken: a target here could be gone by the time it's undone.
    public override func registerUndo(withTarget target: Any, selector: Selector, object anObject: Any?) {}
    public override func removeAllActions(withTarget target: Any) {}

    private func apply(_ changes: [Change], selecting selection: NSRange, in view: MarkdownTextView) {
        guard let storage = view.textStorage else { return }
        if view.hasMarkedText() { view.unmarkText() }
        isOpen = false
        mode = .applying
        storage.beginEditing()
        for change in changes {
            let range = NSRange(location: change.location, length: change.oldLength)
            if NSMaxRange(range) <= storage.length { storage.replaceCharacters(in: range, with: change.new) }
        }
        storage.endEditing()
        view.didChangeText()
        mode = .editing
        let start = min(selection.location, storage.length)
        let selected = NSRange(location: start, length: min(selection.length, storage.length - start))
        view.showUndone(selected)
    }
}
#endif
