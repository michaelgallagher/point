#if os(macOS)
import AppKit
#else
import UIKit
#endif
import MarkdownKit

extension MarkdownEditing {
    /// Highlights the list items the selection touches (or the cursor's) by writing
    /// `character` and a space at the start of each one's text, replacing any highlight
    /// character from `highlights` already there; nil removes it. One edit across the items'
    /// lines, so one undo. Nil if the cursor isn't in a list, or nothing changes.
    public func highlightListItems(with character: Character?, among highlights: Set<Character>) -> MarkdownEdit? {
        let lines = text.lineRange(for: selection)
        let items = tokens.filter { token in
            guard case .listItem = token.kind, token.syntax.first != nil else { return false }
            return NSLocationInRange(token.range.location, lines) || NSLocationInRange(lines.location, token.range)
        }
        guard !items.isEmpty else { return nil }
        let affected = NSUnionRange(items[0].range, items[items.count - 1].range)
        let original = text.substring(with: affected)
        let edited = NSMutableString(string: original)
        // From the last item, so the earlier positions hold. The selection grows and shrinks
        // with the changes inside it, so it still covers the same items.
        var start = selection.location, end = NSMaxRange(selection)
        for item in items.reversed() {
            let marker = item.syntax[0]
            let existing = Self.listHighlight(after: marker, in: item.range, text: text, highlights: highlights)
                ?? NSRange(location: NSMaxRange(marker), length: 0)
            let replacement = character.map { "\($0) " } ?? ""
            edited.replaceCharacters(in: NSRange(location: existing.location - affected.location, length: existing.length), with: replacement)
            let delta = (replacement as NSString).length - existing.length
            if existing.location < start { start += delta }
            if existing.location <= end { end += delta }
        }
        guard edited as String != original else { return nil }
        return MarkdownEdit(range: affected, replacement: edited as String,
                            selection: NSRange(location: start, length: max(end - start, 0)))
    }

    /// The highlight character starting a list item's text, with its space: as the styler
    /// reads it.
    static func listHighlight(after marker: NSRange, in item: NSRange, text: NSString, highlights: Set<Character>) -> NSRange? {
        let start = NSMaxRange(marker)
        guard start + 1 <= NSMaxRange(item), start < text.length,
              let scalar = UnicodeScalar(text.character(at: start)),
              highlights.contains(Character(scalar)) else { return nil }
        let next = start + 1
        let ends = next >= NSMaxRange(item) || text.character(at: next) == 10
        guard ends || text.character(at: next) == 32 else { return nil }
        return NSRange(location: start, length: ends ? 1 : 2)
    }
}

/// A highlight colour's everyday name ("Orange"), for menus.
public enum ColourName {
    public static func of(_ color: PlatformColor) -> String {
        #if canImport(AppKit)
        guard let rgb = color.usingColorSpace(.sRGB) else { return "Colour" }
        let hue = rgb.hueComponent, saturation = rgb.saturationComponent, brightness = rgb.brightnessComponent
        #else
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else { return "Colour" }
        #endif
        if saturation < 0.2 { return brightness > 0.9 ? "White" : "Grey" }
        if saturation < 0.45, brightness < 0.75 { return "Brown" }
        switch hue * 360 {
        case ..<15, 345...: return "Red"
        case ..<40: return "Orange"
        case ..<70: return "Yellow"
        case ..<165: return "Green"
        case ..<200: return "Teal"
        case ..<250: return "Blue"
        case ..<290: return "Purple"
        default: return "Pink"
        }
    }
}
