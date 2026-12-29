import AppKit
import SwiftUI

// How bookmarked notes look in the note list: at the top of a folder that lists them first, a
// pale band behind them all; anywhere else, a ribbon at the end of the note's row.

/// Their colours: orange, as blue is the selection and unread notes, and green is what's read.
enum BookmarkLook {
    static let ribbon = dynamic(light: 0xD9480F, dark: 0xFF8A4C)
    static let band = dynamic(light: 0xFFF8EA, dark: 0x26231C)
    static let bandLine = dynamic(light: 0xF3E6C8, dark: 0x38322A)

    private static func dynamic(light: Int, dark: Int) -> NSColor {
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return NSColor(name: nil) { color($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) }
    }
}

/// The ribbon: at the end of a bookmarked note's row, and before the heading over them.
struct BookmarkRibbon: View {
    /// On the selection's blue, white.
    var isEmphasized = false
    static let width: CGFloat = 10

    var body: some View {
        Image(systemName: "bookmark.fill")
            .font(.caption)
            .foregroundStyle(isEmphasized ? Color.white : Color(nsColor: BookmarkLook.ribbon))
            .frame(width: Self.width)
    }
}

/// The band behind a folder's bookmarks, as wide as the list, with a line at its top and foot.
/// It's in the table, beneath its rows, so it scrolls with them.
final class BookmarkBand: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        BookmarkLook.band.setFill()
        bounds.fill()
        BookmarkLook.bandLine.setFill()
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: 0, y: 0, width: bounds.width, height: pixel).fill()
        NSRect(x: 0, y: bounds.height - pixel, width: bounds.width, height: pixel).fill()
    }
}
