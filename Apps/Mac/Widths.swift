import AppKit
import SwiftUI

/// How wide a window is, which decides how it lays itself out (see "Widths" in
/// plan/collections-and-margin.md): wide, the collections and notes as two columns and a
/// margin beside the text; medium, one column for both; narrow, the note alone.
enum WidthClass: String, CaseIterable, Identifiable, Sendable {
    case narrow, medium, wide
    var id: Self { self }
    var title: String {
        switch self {
        case .narrow: "Narrow"
        case .medium: "Medium"
        case .wide: "Wide"
        }
    }
}

/// The widths the layout turns on: the thresholds between the classes, the columns' widths,
/// and when the margin fits beside the text. One set for the app, tunable live in a debug
/// build (Debug › Widths…) and kept there between runs, so a setting can be lived with; a
/// release build uses the defaults.
@MainActor final class Widths: ObservableObject {
    static let shared = Widths()

    /// A window at least this wide is wide.
    @Published var wide: Double { didSet { keep(wide, "wide") } }
    /// A window at least this wide (and narrower than `wide`) is medium; narrower, narrow.
    @Published var medium: Double { didSet { keep(medium, "medium") } }
    /// The collections column, in a wide window.
    @Published var collectionsColumn: Double { didSet { keep(collectionsColumn, "collectionsColumn") } }
    /// The notes column, in a wide window (and the one column at medium).
    @Published var notesColumn: Double { didSet { keep(notesColumn, "notesColumn") } }
    /// The margin beside the text.
    @Published var margin: Double { didSet { keep(margin, "margin") } }
    /// The space between the text and the margin.
    @Published var marginGap: Double { didSet { keep(marginGap, "marginGap") } }
    /// The narrowest the text may be with the margin beside it: any narrower, the margin folds.
    @Published var narrowestText: Double { didSet { keep(narrowestText, "narrowestText") } }

    /// Notes narrower than this show a split's sides one above the other, not side by side.
    @Published var stackedSplit: Double { didSet { keep(stackedSplit, "stackedSplit") } }

    /// Switches for each collapse, so a step can be turned off to compare with and without.
    @Published var collapsesAtMedium: Bool { didSet { keep(collapsesAtMedium, "collapsesAtMedium") } }
    @Published var collapsesAtNarrow: Bool { didSet { keep(collapsesAtNarrow, "collapsesAtNarrow") } }
    @Published var foldsMargin: Bool { didSet { keep(foldsMargin, "foldsMargin") } }

    static let defaults = (wide: 1200.0, medium: 800.0, collectionsColumn: 212.0, notesColumn: 300.0,
                           margin: 300.0, marginGap: 32.0, narrowestText: 460.0, stackedSplit: 640.0)

    private init() {
        let d = Self.defaults
        wide = Self.read("wide") ?? d.wide
        medium = Self.read("medium") ?? d.medium
        collectionsColumn = Self.read("collectionsColumn") ?? d.collectionsColumn
        notesColumn = Self.read("notesColumn") ?? d.notesColumn
        margin = Self.read("margin") ?? d.margin
        marginGap = Self.read("marginGap") ?? d.marginGap
        narrowestText = Self.read("narrowestText") ?? d.narrowestText
        stackedSplit = Self.read("stackedSplit") ?? d.stackedSplit
        collapsesAtMedium = Self.read("collapsesAtMedium") ?? true
        collapsesAtNarrow = Self.read("collapsesAtNarrow") ?? true
        foldsMargin = Self.read("foldsMargin") ?? true
    }

    /// The class of a window this wide, with any collapse switched off treated as the class above.
    func widthClass(forWindow width: CGFloat) -> WidthClass {
        let width = Double(width)
        if width >= wide { return .wide }
        if width >= medium { return collapsesAtMedium ? .medium : .wide }
        if collapsesAtNarrow { return .narrow }
        return collapsesAtMedium ? .medium : .wide
    }

    /// Whether the margin fits beside text in a space this wide (a side of the window, less
    /// whatever else it holds), leaving the text at least `narrowestText` (with the room either
    /// side of it). Always, with folding off.
    func marginFits(in width: CGFloat) -> Bool {
        !foldsMargin || Double(width) - margin - marginGap - Self.textSides >= narrowestText
    }

    /// Whether a split of notes this wide goes one above the other.
    func stacksSplit(in width: CGFloat) -> Bool { width > 0 && Double(width) < stackedSplit }

    /// The least room at the left of a note's text and the right of its margin, together.
    static let textSides = 28.0 * 2

    func reset() {
        let d = Self.defaults
        (wide, medium, collectionsColumn, notesColumn) = (d.wide, d.medium, d.collectionsColumn, d.notesColumn)
        (margin, marginGap, narrowestText, stackedSplit) = (d.margin, d.marginGap, d.narrowestText, d.stackedSplit)
        (collapsesAtMedium, collapsesAtNarrow, foldsMargin) = (true, true, true)
    }

    // Kept only in a debug build: a release build always starts from the defaults.
    private static func read<T>(_ key: String) -> T? {
        #if DEBUG
        UserDefaults.standard.object(forKey: "widths." + key) as? T
        #else
        nil
        #endif
    }

    private func keep(_ value: Any, _ key: String) {
        #if DEBUG
        UserDefaults.standard.set(value, forKey: "widths." + key)
        #endif
    }
}

#if DEBUG
/// A debug build's panel for tuning the widths by eye, as the bar blur's is: the thresholds,
/// the columns, the margin, and a switch for each collapse. It also shows the front window's
/// width and class as it's resized.
@MainActor enum WidthsTuner {
    private static var panel: NSPanel?

    static func show() {
        if let panel { return panel.orderFront(nil) }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Widths"
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: TunerView(widths: .shared))
        panel.center()
        panel.orderFront(nil)
        self.panel = panel
    }

    private struct TunerView: View {
        @ObservedObject var widths: Widths
        /// The main window's width, read as it changes.
        @State private var windowWidth: CGFloat = 0

        var body: some View {
            Form {
                Section {
                    LabeledContent("Window") {
                        Text("\(Int(windowWidth)) pt · \(widths.widthClass(forWindow: windowWidth).title)")
                            .monospacedDigit()
                    }
                }
                Section("Classes") {
                    row("Wide from", $widths.wide, 900...1800)
                    row("Medium from", $widths.medium, 500...1400)
                    Toggle("Collapse at medium", isOn: $widths.collapsesAtMedium)
                    Toggle("Collapse at narrow", isOn: $widths.collapsesAtNarrow)
                }
                Section("Columns") {
                    row("Sidebar", $widths.collectionsColumn, 150...320)
                    row("Notes", $widths.notesColumn, 200...440)
                }
                Section("Margin") {
                    row("Width", $widths.margin, 160...400)
                    row("Gap", $widths.marginGap, 0...80)
                    row("Narrowest text", $widths.narrowestText, 320...800)
                    Toggle("Fold when there's no room", isOn: $widths.foldsMargin)
                }
                Section("Split") { row("Stacked below", $widths.stackedSplit, 420...1000) }
                HStack {
                    Spacer()
                    Button("Reset") { widths.reset() }
                }
            }
            .formStyle(.grouped)
            .frame(width: 380)
            .onAppear(perform: measure)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { _ in measure() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { _ in measure() }
        }

        private func measure() {
            if let window = NSApp.mainWindow ?? NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) {
                windowWidth = window.frame.width
            }
        }

        private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
            LabeledContent(title) {
                HStack {
                    Slider(value: value, in: range, step: 10)
                    Text("\(Int(value.wrappedValue))").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
            }
        }
    }
}
#endif
