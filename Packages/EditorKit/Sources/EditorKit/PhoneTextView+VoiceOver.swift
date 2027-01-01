#if os(iOS)
import MarkdownKit
import UIKit

/// VoiceOver. A text view is one thing to it, its text as it's stored: it read out the hidden
/// Markdown, the properties too, and couldn't tick a to-do or open a link. So while the note isn't
/// being typed in, it's a stop for each of its parts (`SpokenNote`), after the title and what's
/// under it. Typed in, or with its Markdown showing, it's the system's text view again.
///
/// Nothing here is worked out until it's asked for, so it costs nothing with VoiceOver off.
extension PhoneTextView {
    var speaksInParts: Bool { !isFirstResponder && !showsMarkdown }

    public override var isAccessibilityElement: Bool {
        get { speaksInParts ? false : super.isAccessibilityElement }
        set { super.isAccessibilityElement = newValue }
    }

    /// Being typed in: the words, without the Markdown.
    public override var accessibilityValue: String? {
        get { showsMarkdown ? super.accessibilityValue : SpokenNote.visibleText(of: textStorage, from: bodyStart) }
        set { super.accessibilityValue = newValue }
    }

    public override var accessibilityElements: [Any]? {
        get {
            guard speaksInParts else { return super.accessibilityElements }
            let parts: [Any] = currentSpokenElements().compactMap { element in
                guard case .block(let index) = element.part.kind else { return element }
                return index < blockEmbedViews.count ? blockEmbedViews[index].view : nil
            }
            return (header.map { [$0] } ?? []) + parts
        }
        set { super.accessibilityElements = newValue }
    }

    /// Links, in the rotor: each stop that has any. (Headings have theirs from the system.)
    public override var accessibilityCustomRotors: [UIAccessibilityCustomRotor]? {
        get {
            guard speaksInParts else { return super.accessibilityCustomRotors }
            return [UIAccessibilityCustomRotor(systemType: .link) { [weak self] search in
                guard let self else { return nil }
                let all = currentSpokenElements()
                let from = all.firstIndex { $0 === search.currentItem.targetElement }
                let found = search.searchDirection == .next
                    ? all[(from.map { $0 + 1 } ?? 0)...].first { !$0.part.links.isEmpty }
                    : all[..<(from ?? 0)].last { !$0.part.links.isEmpty }
                return found.map { UIAccessibilityCustomRotorItemResult(targetElement: $0, targetRange: nil) }
            }]
        }
        set { super.accessibilityCustomRotors = newValue }
    }

    /// The note's parts as they are now. Those before and after a change stay the same objects, so
    /// VoiceOver stays where it is.
    func currentSpokenElements() -> [SpokenElement] {
        restylePendingForVoiceOver()
        guard !spokenIsCurrent else { return spokenElements }
        var parts = SpokenNote.parts(of: textStorage, tokens: tokens, bodyStart: bodyStart)
        if parts.isEmpty {
            // Somewhere to start writing.
            parts = [.init(kind: .text, range: NSRange(location: textStorage.length, length: 0), text: "")]
        }
        let old = spokenElements
        var before = 0
        while before < min(old.count, parts.count), old[before].part.text == parts[before].text { before += 1 }
        var after = 0
        while after < min(old.count, parts.count) - before, old[old.count - 1 - after].part.text == parts[parts.count - 1 - after].text { after += 1 }
        // As many as there were: what's changed was changed where it is.
        if old.count == parts.count { before = parts.count; after = 0 }
        spokenElements = parts.enumerated().map { index, part in
            let kept = index < before ? old[index] : index >= parts.count - after ? old[old.count - (parts.count - index)] : nil
            let element = kept ?? SpokenElement(in: self)
            element.part = part
            return element
        }
        spokenIsCurrent = true
        return spokenElements
    }

    /// An edit not yet restyled is a moment behind: what's hidden isn't known till it is.
    private func restylePendingForVoiceOver() {
        if pendingRestyle != nil { restylePending() }
    }

    /// Starts typing at a part's words.
    fileprivate func edit(_ part: SpokenNote.Part) {
        guard isEditable else { return }
        placeCursor(at: part.range.location)
        becomeFirstResponder()
    }

    /// Typing starts and stops: what there is to go through changes.
    public override func becomeFirstResponder() -> Bool {
        let was = isFirstResponder, became = super.becomeFirstResponder()
        if became, !was, UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: self) }
        return became
    }

    public override func resignFirstResponder() -> Bool {
        let was = isFirstResponder, resigned = super.resignFirstResponder()
        if resigned, was, UIAccessibility.isVoiceOverRunning, speaksInParts {
            let place = selectedRange.location
            let element = currentSpokenElements().last { $0.part.range.location <= place } ?? spokenElements.first
            UIAccessibility.post(notification: .layoutChanged, argument: element)
        }
        return resigned
    }
}

/// One of a note's parts, for VoiceOver.
final class SpokenElement: UIAccessibilityElement {
    private weak var textView: PhoneTextView?
    var part = SpokenNote.Part(kind: .text, range: NSRange(location: 0, length: 0), text: "")

    init(in textView: PhoneTextView) {
        self.textView = textView
        super.init(accessibilityContainer: textView)
    }

    private var isEditable: Bool { textView?.isEditable == true }

    /// The link a double tap opens: the only one, where that's all there is, or there's no
    /// editing. (Any others are actions.)
    private var mainLink: SpokenNote.Link? {
        part.kind != .code && (part.isOnlyLink || (!isEditable && part.links.count == 1)) ? part.links.first : nil
    }

    override var accessibilityLabel: String? {
        get {
            if !part.text.isEmpty { return part.text }
            if case .task = part.kind { return "Empty to-do" }
            return textView?.accessibilityLabel
        }
        set {}
    }

    override var accessibilityValue: String? {
        get { if case .task(_, let done) = part.kind { done ? "Done" : "Not done" } else { part.text.isEmpty ? "Empty" : nil } }
        set {}
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get {
            switch part.kind {
            case .heading: mainLink == nil ? .header : [.header, .link]
            case .task: .button
            case .image: [.image, .button]
            case .text, .code, .block: mainLink == nil ? .staticText : .link
            }
        }
        set {}
    }

    override var accessibilityHint: String? {
        get {
            switch part.kind {
            case .task(_, let done): done ? "Marks it not done." : "Marks it done."
            case .image: "Opens the image."
            case .text, .heading, .code, .block: mainLink == nil && isEditable ? "Edits the note here." : nil
            }
        }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        guard let textView else { return false }
        switch part.kind {
        case .task(let mark, let done):
            textView.tick(mark, done: !done)
            _ = textView.currentSpokenElements()
            return true
        case .image(let url):
            textView.onOpenImage?(url)
            return true
        case .text, .heading, .code, .block:
            if let link = mainLink { return open(link) }
            guard isEditable else { return false }
            textView.edit(part)
            return true
        }
    }

    private func open(_ link: SpokenNote.Link) -> Bool {
        guard let textView, let target = textView.target(of: link.token) else { return false }
        textView.open(target)
        return true
    }

    /// Its links, editing it where a double tap does something else, and while reading, what a
    /// selection offers (Highlight, Add to notes), for all of it.
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard let textView else { return nil }
            var actions = part.links.filter { $0 != mainLink }.map { link in
                UIAccessibilityCustomAction(name: "Open \(link.text)") { [weak self] _ in self?.open(link) ?? false }
            }
            var editsByTap = mainLink == nil
            if case .task = part.kind { editsByTap = false }
            if case .image = part.kind { editsByTap = false }
            if isEditable, !editsByTap {
                actions.append(UIAccessibilityCustomAction(name: "Edit") { [weak self] _ in
                    guard let self, let textView = self.textView else { return false }
                    textView.edit(part)
                    return true
                })
            }
            if !isEditable, !part.text.isEmpty {
                for case let action as UIAction in textView.editMenuActions?(part.range) ?? [] {
                    actions.append(UIAccessibilityCustomAction(name: action.title) { _ in
                        action.performWithSender(nil, target: nil)
                        return true
                    })
                }
            }
            return actions.isEmpty ? nil : actions
        }
        set {}
    }

    /// Where it is on the screen now, its checkbox or number too: as wide as the text.
    override var accessibilityFrame: CGRect {
        get {
            guard let textView, let screen = textView.window?.screen, let frame = frameInTextView else { return .zero }
            return textView.convert(frame, to: screen.coordinateSpace)
        }
        set {}
    }

    private var frameInTextView: CGRect? {
        guard let textView else { return nil }
        if case .image(let url) = part.kind, let view = textView.imageViews.first(where: { $0.url == url && $0.range == part.range }) { return view.frame }
        let manager = textView.pointLayoutManager, inset = textView.textContainerInset
        let width = textView.bounds.width - inset.left - inset.right
        let length = textView.textStorage.length
        guard length > 0, part.range.length > 0, NSMaxRange(part.range) <= length else {
            return CGRect(x: inset.left, y: textView.caretRect(for: textView.endOfDocument).minY, width: width, height: 44)
        }
        manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(part.range)))
        let glyphs = manager.glyphRange(forCharacterRange: part.range, actualCharacterRange: nil)
        let words = manager.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
        return CGRect(x: inset.left, y: words.minY + inset.top, width: width, height: words.height)
    }

    /// Brought into sight as VoiceOver gets to it.
    override func accessibilityElementDidBecomeFocused() {
        guard let textView, let frame = frameInTextView else { return }
        let shown = textView.bounds.inset(by: textView.adjustedContentInset)
        guard frame.minY < shown.minY || frame.maxY > shown.maxY else { return }
        // (One taller than the screen, from its top.)
        let top = frame.height > shown.height || frame.minY < shown.minY ? frame.minY : frame.maxY - shown.height
        let most = max(textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom, -textView.adjustedContentInset.top)
        textView.setContentOffset(CGPoint(x: textView.contentOffset.x, y: min(max(top - textView.adjustedContentInset.top, -textView.adjustedContentInset.top), most)), animated: false)
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }
}
#endif
