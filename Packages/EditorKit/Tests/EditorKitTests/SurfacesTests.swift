#if os(macOS)
import AppKit
import Testing
@testable import EditorKit

@MainActor struct SurfacesTests {
    private func hex(_ color: NSColor, in name: NSAppearance.Name) -> String {
        var text = ""
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            let c = NSColor(cgColor: color.cgColor)!.usingColorSpace(.sRGB)!
            text = String(format: "%02X%02X%02X %.2f", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                          Int((c.blueComponent * 255).rounded()), c.alphaComponent)
        }
        return text
    }

    @Test func darkModeHasItsOwnColours() {
        for name in [NSAppearance.Name.darkAqua, .accessibilityHighContrastDarkAqua] {
            #expect(hex(.pointPage, in: name) == "14171C 1.00")
            #expect(hex(.pointSidebar, in: name) == "1B1F26 1.00")
            #expect(hex(.pointPanel, in: name) == "1E232B 1.00")
            #expect(hex(.pointWindow, in: name) == "14171C 1.00")
        }
    }

    @Test func lightModeKeepsTheSystems() {
        #expect(hex(.pointPage, in: .aqua) == hex(.textBackgroundColor, in: .aqua))
        #expect(hex(.pointPanel, in: .aqua) == hex(.textBackgroundColor, in: .aqua))
        #expect(hex(.pointWindow, in: .aqua) == hex(.windowBackgroundColor, in: .aqua))
        #expect(NSColor.pointSidebar.usingColorSpace(.sRGB) != nil)
        #expect(hex(.pointSidebar, in: .aqua).hasSuffix("0.00"))
    }

    /// The bars wash their blur with the page's colour, made paler: still each mode's own.
    @Test func aPalerPageFollowsTheMode() {
        let wash = NSColor.pointPage.withAlphaComponent(0.5)
        #expect(hex(wash, in: .darkAqua) == "14171C 0.50")
        #expect(hex(wash, in: .aqua) == "FFFFFF 0.50")
    }

    @Test func theEditorIsOnThePage() {
        #expect(MarkdownTextView.makeScrollable().1.backgroundColor == .pointPage)
    }
}
#endif
