#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// A chip: a tag, wherever it is, or on the Mac a filter in use. The same shape, in two colours:
/// a tag's is a warm grey, as blue is for filters and links.
public enum ChipLook {
    /// About as round for its height as the Mac's bigger controls (9 points on 28), so a chip
    /// looks the same shape, smaller: 8 on 22.
    public static func cornerRadius(height: CGFloat) -> CGFloat { (height * 0.35).rounded() }
    /// How strong a fill is, of its chip's colour. (It shows on a white page and a dark one.)
    public static let fill: CGFloat = 0.1
    /// And an outline: a tag's is a darker colour, so it's fainter.
    public static let filterOutline: CGFloat = 0.35, tagOutline: CGFloat = 0.22

    /// A tag's words, and paler, its fill and outline.
    public static let tag: PlatformColor = {
        let light = PlatformColor(red: 0x71 / 255, green: 0x60 / 255, blue: 0x4C / 255, alpha: 1)
        let dark = PlatformColor(red: 0xD1 / 255, green: 0xBE / 255, blue: 0xA2 / 255, alpha: 1)
        #if canImport(AppKit)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
        #else
        return UIColor { $0.userInterfaceStyle == .dark ? dark : light }
        #endif
    }()
}
