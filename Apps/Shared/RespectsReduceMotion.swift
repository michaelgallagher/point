import SwiftUI

extension View {
    /// With Reduce Motion on, everything in here changes at once rather than moving.
    func respectsReduceMotion() -> some View { modifier(RespectsReduceMotion()) }
}

private struct RespectsReduceMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var isReduced

    func body(content: Content) -> some View {
        content.transaction { transaction in
            guard isReduced else { return }
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }
}
