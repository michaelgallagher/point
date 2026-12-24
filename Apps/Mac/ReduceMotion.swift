import AppKit
import SwiftUI

/// Reduce Motion, from System Settings, for what AppKit moves (see `respectsReduceMotion` for
/// what SwiftUI does).
@MainActor enum Motion {
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
