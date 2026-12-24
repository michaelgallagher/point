import AppKit
import SwiftUI

/// The one-column sidebar's new look (see "One column" in plan/refining.md): a very pale tint
/// of its own, one left edge, and proper titles. Being tried: on from Debug › One Column…, in a
/// debug build; the sidebar is as it was without it, and in a release build.
@MainActor final class ColumnLook: ObservableObject {
    static let shared = ColumnLook()

    @Published var isOn: Bool { didSet { keep(isOn, "isOn") } }
    /// How strong the tint is: none is the page's white, 1 the first sketches' blue.
    @Published var strength: Double { didSet { keep(strength, "strength") } }
    /// The tint's colour, in degrees around the wheel.
    @Published var hue: Double { didSet { keep(hue, "hue") } }
    /// The selected row as a white card, as first sketched, rather than a soft blue.
    @Published var selectsInWhite: Bool { didSet { keep(selectsInWhite, "selectsInWhite") } }

    /// Scrolls the list to the first person under a letter; set by the list showing.
    var jump: ((String) -> Void)?

    static let defaults = (strength: 0.35, hue: 212.0)

    private init() {
        isOn = Self.read("isOn") ?? false
        strength = Self.read("strength") ?? Self.defaults.strength
        hue = Self.read("hue") ?? Self.defaults.hue
        selectsInWhite = Self.read("selectsInWhite") ?? false
    }

    var background: Color { ColumnColors.background(strength: strength, hue: hue) }

    private static func read<T>(_ key: String) -> T? {
        #if DEBUG
        UserDefaults.standard.object(forKey: "columnLook." + key) as? T
        #else
        nil
        #endif
    }

    private func keep(_ value: Any, _ key: String) {
        #if DEBUG
        UserDefaults.standard.set(value, forKey: "columnLook." + key)
        #endif
    }
}

/// The look's colours, light and dark.
enum ColumnColors {
    static let ink = pair(0x16283D, 0xE9F0F8)
    static let grey = pair(0x53657A, 0x9DB0C5)
    static let line = pair(0xDCE5EF, 0x2D3A4A)
    static let blue = pair(0x0A5CC4, 0x7DB6FF)
    static let selected = pair(0xDCEAFB, 0x35485F)
    static let selectedCard = pair(0xFFFFFF, 0x35485F)
    static let selectedInk = pair(0x0B3F8F, 0xFFFFFF)
    static let selectedGrey = pair(0x3F628F, 0xC3D3E5)
    static let bubble = pair(0x24364B, 0xE9F0F8)
    static let bubbleInk = pair(0xFFFFFF, 0x16283D)

    /// What an icon can be coloured.
    enum Hue: CaseIterable {
        case blue, amber, green, purple, red, teal, pink, slate
        var color: Color {
            switch self {
            case .blue: pair(0x0A78F0, 0x4C9DFF)
            case .amber: pair(0xC77700, 0xF0A53A)
            case .green: pair(0x23893F, 0x4FC46E)
            case .purple: pair(0x8A4BD0, 0xB98AF0)
            case .red: pair(0xD1443A, 0xFF7B70)
            case .teal: pair(0x0D8390, 0x3FC0CD)
            case .pink: pair(0xC93B7C, 0xF57FB0)
            case .slate: pair(0x5F6B7A, 0x9FB0C3)
            }
        }

        /// The top folders' colours, each its own while there are enough: picked by its name, so
        /// they don't change as folders are put in another order, and are the same on another Mac.
        static func forFolders(_ paths: [String]) -> [String: Hue] {
            let hues = allCases.filter { $0 != .slate }
            var given: [String: Hue] = [:], free = hues
            for path in paths.sorted() {
                if free.isEmpty { free = hues }
                let hash = path.lowercased().utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
                given[path] = free.remove(at: Int((hash ^ (hash >> 32)) % UInt64(free.count)))
            }
            return given
        }
    }

    static func background(strength: Double, hue: Double) -> Color {
        let light = NSColor(hue: hue / 360, saturation: 0.06 * strength, brightness: 1 - 0.028 * strength, alpha: 1)
        // Dark has room for more of it: a pale tint's worth is still a blue-black.
        let dark = NSColor(hue: hue / 360, saturation: min(0.44, 0.15 + 0.6 * strength), brightness: 0.19, alpha: 1)
        return dynamic(light, dark)
    }

    private static func pair(_ light: Int, _ dark: Int) -> Color { dynamic(rgb(light), rgb(dark)) }
    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}

#if DEBUG
/// A debug build's panel for the new look: on or off, and its tint, by eye.
@MainActor enum ColumnLookTuner {
    private static var panel: NSPanel?

    static func show() {
        if let panel { return panel.orderFront(nil) }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 260), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "One column"
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: TunerView(look: .shared))
        panel.center()
        panel.orderFront(nil)
        self.panel = panel
    }

    private struct TunerView: View {
        @ObservedObject var look: ColumnLook

        var body: some View {
            Form {
                Toggle("New look", isOn: $look.isOn)
                LabeledContent("Tint") {
                    Slider(value: $look.strength, in: 0...1)
                    Text(look.strength.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                LabeledContent("Colour") {
                    Slider(value: $look.hue, in: 0...360)
                    Text(look.hue.formatted(.number.precision(.fractionLength(0)))).monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                Picker("Selected row", selection: $look.selectsInWhite) {
                    Text("Soft blue").tag(false)
                    Text("White").tag(true)
                }
                Button("Reset") { (look.strength, look.hue, look.selectsInWhite) = (ColumnLook.defaults.strength, ColumnLook.defaults.hue, false) }
            }
            .formStyle(.grouped)
            .frame(width: 340)
        }
    }
}
#endif
