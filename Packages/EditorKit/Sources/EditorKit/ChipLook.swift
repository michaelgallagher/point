#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// A chip: a tag, wherever it is, and on the Mac a filter in use, so the two look the same.
public enum ChipLook {
    /// About as round for its height as the Mac's bigger controls (9 points on 28), so a chip
    /// looks the same shape, smaller: 8 on 22.
    public static func cornerRadius(height: CGFloat) -> CGFloat { (height * 0.35).rounded() }
    /// (Both show on a white page and a dark one.)
    public static let fill = PlatformColor.controlAccentColor.withAlphaComponent(0.1)
    public static let outline = PlatformColor.controlAccentColor.withAlphaComponent(0.35)
}
