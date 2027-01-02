#if os(macOS)
import AppKit

/// What Point's Mac windows are drawn on. In light mode, the system's own colours; in dark mode,
/// a darker, slightly blue set in place of its grey (chosen by Mike from sketches, 2 January 2027).
/// Three steps, each a little lighter than the last, so a panel stands clear of the page.
public extension NSColor {
    /// Notes, the list of notes, and the bars over them.
    static let pointPage = surface(dark: 0x14171C, light: .textBackgroundColor)
    /// Behind the sidebar's places. In light mode, nothing: the system's sidebar shows.
    static let pointSidebar = surface(dark: 0x1B1F26, light: .clear)
    /// What floats over the page: the palette, a note's margin, a tab being dragged.
    static let pointPanel = surface(dark: 0x1E232B, light: .textBackgroundColor)
    /// The window itself, seen where nothing's drawn over it.
    static let pointWindow = surface(dark: 0x14171C, light: .windowBackgroundColor)

    private static func surface(dark hex: Int, light: NSColor) -> NSColor {
        let dark = NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}
#endif
