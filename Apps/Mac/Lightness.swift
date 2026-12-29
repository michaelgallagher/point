import AppKit
import Combine
import EditorKit
import SwiftUI

/// How the app looks, in the parts made lighter (see plan/lightness.md). `lighter` is the look
/// Point has, and a release build's always it. `today` is the one before, which a debug build can
/// still switch to while it runs (Debug › Lightness…), or change each part by itself.
struct LightLook: Hashable, Codable, Sendable {
    enum Tabs: String, Codable, CaseIterable, Sendable {
        /// In a grey rail, the current one raised on white.
        case rail
        /// No rail: the current one on pale grey, as a selected row is.
        case plain
        /// Only their titles, the current one darker.
        case words
    }

    enum Headings: String, Codable, CaseIterable, Sendable {
        /// As chosen in Settings.
        case asSet
        /// The first two a little larger than the text, the rest its size.
        case quiet
        /// All the text's size, in bold.
        case oneSize
    }

    // Rows. (Nil: from Settings' density.)
    /// The places column: Inbox, Tags, folders.
    var placeRow: Double?
    /// Notes, tags and people.
    var noteRow: Double?
    var showsPlaceCounts = true
    var colorsPlaceIcons = true

    // The bar along the top.
    var isBarSlim = false
    var tabs = Tabs.rail

    // Searching and filtering.
    var fillsSearchField = true
    /// Grey pills behind filters that aren't in use. (One in use is always coloured.)
    var fillsFilters = true

    // A note.
    var showsPath = true
    /// The title's size, at the usual text scale. (Nil: 24 for 15-point text.)
    var titleSize: Double?
    var tags = Typography.TagShape.pill
    /// People (and tags, as words) coloured, or in grey with the rest.
    var colorsProperties = true
    /// (Nil: from Settings, as is the line height.)
    var textSize: Double?
    var lineHeight: Double?
    var headings = Headings.asSet
    /// Tags written in the text.
    var textTags = Typography.TagShape.pill
    var bullets = Typography.Bullet.dot

    // Shapes.
    /// One shape everywhere: controls and highlights with the same corners, a filter in use
    /// drawn as a tag's chip is, and nothing a pill.
    var isOneShape = false
    /// A list note's bar and headings, held under the top bar, with type its size and its line.
    var listBarsLikeTop = false

    /// Tags follow the facts on one line only as words: with a shape, they have a line of their
    /// own, as a line of words and boxes wraps badly.
    var isPropertiesOneLine: Bool { tags == .word }
    /// Between the lines under a title, each `headerLine` tall, so they're evenly apart. (Nil:
    /// each line's own spacing, as today.)
    var headerGap: CGFloat? { tags == .pill ? nil : 8 }
    static let headerLine: CGFloat = 20
    /// A chip, a filter's or a tag's: clear of the bar's buttons (28), and short enough that tags
    /// in rows one after another are well apart.
    static let chipHeight: CGFloat = 20

    static let today = LightLook()

    /// From saved settings, over the lighter look: what's been chosen is kept as parts are
    /// added and taken away.
    static func from(saved: String) -> LightLook? {
        func parts(_ data: Data?) -> [String: Any]? { data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        guard let chosen = parts(saved.data(using: .utf8)), let usual = parts(try? JSONEncoder().encode(LightLook.lighter)),
              let data = try? JSONSerialization.data(withJSONObject: usual.merging(chosen) { $1 }),
              let look = try? JSONDecoder().decode(LightLook.self, from: data) else { return nil }
        return look
    }

    /// As Mike settled it, 26 December 2026. Rows' heights and the type's sizes are left out, as
    /// they're for Settings to say (Density, and Text: see `Typography.usual`).
    static let lighter = LightLook(
        showsPlaceCounts: true, colorsPlaceIcons: true,
        isBarSlim: true, tabs: .rail, fillsSearchField: true, fillsFilters: false,
        showsPath: false, tags: .chip, colorsProperties: true,
        textTags: .chip, bullets: .dash,
        isOneShape: true, listBarsLikeTop: true)

    /// The look now. Read by sizes worked out away from a view; set only by `Lightness`, on the
    /// main thread, where every one of them is read.
    nonisolated(unsafe) fileprivate(set) static var now = LightLook.lighter

    /// A row in a table: its height with one line and with two. (The second line and its gap
    /// take what they do in Settings' densities.)
    func rowHeight(places: Bool, density: VaultModel.SidebarDensity) -> CGFloat {
        (places ? placeRow : noteRow).map { CGFloat($0) } ?? (isOneShape && density == .comfortable ? 28 : density.rowHeight)
    }

    func twoLineHeight(density: VaultModel.SidebarDensity) -> CGFloat {
        noteRow.map { CGFloat($0) + 17 } ?? (isOneShape && density == .comfortable ? 45 : density.twoLineHeight)
    }

    /// The type for a note, from what's chosen in Settings.
    func typography(from set: Typography) -> Typography {
        var type = set
        if let textSize { type.bodySize = textSize }
        if let lineHeight { type.lineHeight = lineHeight }
        type.tagShape = textTags
        type.bullet = bullets
        type.hasEvenMarks = isOneShape
        switch headings {
        case .asSet: break
        case .quiet:
            type.headings = [.init(size: 17 / 14, weight: .semibold), .init(size: 15 / 14, weight: .semibold)]
                + Array(repeating: .init(size: 1, weight: .semibold), count: 4)
        case .oneSize:
            type.headings = Array(repeating: .init(size: 1, weight: .bold), count: 6)
        }
        return type
    }

    /// A title's size, before the text's scale: as set in Settings. (Before the lighter look, it
    /// went with the text's.)
    @MainActor func titleSize(in store: VaultStore) -> Double {
        titleSize ?? (isOneShape ? store.noteTitleSize : 24 * store.noteTypography.bodySize / 15)
    }
}

extension Typography {
    /// The Mac's type until Settings says otherwise: quieter headings than the iPhone's
    /// (18 and 16 points, then the text's size).
    static let usual: Typography = {
        var type = Typography()
        type.bodySize = 14
        type.lineHeight = 1.3
        type.headings = [.init(size: 18.0 / 14, weight: .semibold), .init(size: 16.0 / 14, weight: .semibold)]
            + Array(repeating: .init(size: 1, weight: .semibold), count: 4)
        return type
    }()
}

/// Corners that run side by side: a box inside another has the outer one's corner, less the gap
/// between them. macOS draws the window and its popovers, so the controls' corner is worked out
/// from those, and the room round a popover's contents, and Point's own panels, from the
/// controls'. (Each takes what it is today, for that look.)
@MainActor enum Corners {
    /// Measured from pictures of them, on macOS 27.
    static let window: CGFloat = 16, popover: CGFloat = 19
    /// A control in the slim bar is 6 points in from the window's top and side, which would make
    /// it 10. A selected sidebar row, which macOS draws, has about 8. Between the two, so it
    /// looks right beside either.
    static let control: CGFloat = 9
    /// A row in a menu, and the field over it: less tall than a control, so a little less round.
    static let menu: CGFloat = 8

    /// The room round what's in a popover.
    static func popoverInset(_ today: CGFloat) -> CGFloat { LightLook.now.isOneShape ? popover - menu : today }
    /// A panel of Point's own, with controls (or a menu's rows) this far inside it.
    static func panel(_ today: CGFloat, inset: CGFloat, ofRows: Bool = false) -> CGFloat {
        LightLook.now.isOneShape ? (ofRows ? menu : control) + inset : today
    }
}

/// A control's corners: what they are today, or the one size for all.
@MainActor func controlCorner(_ today: CGFloat) -> CGFloat { LightLook.now.isOneShape ? Corners.control : today }

/// A row in a drop-down, a pop-out or a picker: as tall as one in macOS's own menus (measured on
/// macOS 27), as they open from the same places.
@MainActor func menuRow(_ today: CGFloat) -> CGFloat { LightLook.now.isOneShape ? 24 : today }
/// Its corners, and those of the field over it, so their edges and curves line up.
@MainActor func menuCorner(_ today: CGFloat) -> CGFloat { LightLook.now.isOneShape ? Corners.menu : today }

/// The room at a chip's ends.
@MainActor func chipInset(_ today: CGFloat) -> CGFloat { LightLook.now.isOneShape ? 8 : today }

/// The corners of something as small as a chip: the same shape as a control's, for its height.
@MainActor func chipCorner(_ today: CGFloat) -> CGFloat { LightLook.now.isOneShape ? ChipLook.cornerRadius(height: LightLook.chipHeight) : today }

/// A chip's outline: a pill, or a chip's slightly rounded corners.
struct ChipShape: InsettableShape {
    var isPill: Bool
    private var inset: CGFloat = 0

    init(isPill: Bool) { self.isPill = isPill }

    /// A tag's, or a filter's.
    static var tag: ChipShape { ChipShape(isPill: LightLook.now.tags == .pill) }
    static var filter: ChipShape { ChipShape(isPill: !LightLook.now.isOneShape) }

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        return isPill ? Capsule().path(in: box) : RoundedRectangle(cornerRadius: max(ChipLook.cornerRadius(height: rect.height) - inset, 0), style: .continuous).path(in: box)
    }

    func inset(by amount: CGFloat) -> ChipShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// A chip's fill and outline, in SwiftUI: a filter's, or a tag's as it has in a note's text.
struct ChipFace: View {
    /// For a filter that leaves notes out: paler.
    var isFaint = false
    /// Pointed at: more of its own blue, as grey over it looked drab.
    var isLit = false
    /// A tag's, not a filter's.
    var isTag = false
    private var tint: Color { isTag ? TagChip.tint : .accentColor }

    var body: some View {
        ZStack {
            ChipShape(isPill: false).fill(tint.opacity(ChipLook.fill))
            ChipShape(isPill: false).fill(tint.opacity(isLit || ChipRemove.showsHovers ? 0.07 : 0))
            ChipShape(isPill: false).strokeBorder(tint.opacity(isTag ? ChipLook.tagOutline : ChipLook.filterOutline), lineWidth: 1)
        }
        .opacity(isFaint ? 0.6 : 1)
    }
}

/// The × that takes a tag or a filter away, the same on every chip: in the chip's colour, on more
/// of it when pointed at, its corners running along the chip's. At the chip's end, with its room.
struct ChipRemove: View {
    static let size: CGFloat = 16
    static let room: CGFloat = size + (LightLook.chipHeight - size) / 2
    #if DEBUG
    /// `-PointShowHovers YES`: chips and their × as when pointed at, for a picture.
    static let showsHovers = UserDefaults.standard.bool(forKey: "PointShowHovers")
    #else
    static let showsHovers = false
    #endif

    let help: String
    /// On a grey chip, or a paler one, it's grey too.
    var isBlue = true
    var tint = Color.accentColor
    /// The chip's.
    var height = LightLook.chipHeight
    let action: () -> Void
    @State private var isOver = false

    var body: some View {
        let isLit = isOver || Self.showsHovers, trailing = (height - Self.size) / 2
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isBlue ? AnyShapeStyle(tint) : isLit ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: Self.size, height: Self.size)
                .background {
                    RoundedRectangle(cornerRadius: ChipLook.cornerRadius(height: height) - trailing, style: .continuous)
                        .fill(isBlue ? tint.opacity(0.2) : Color.primary.opacity(0.1))
                        .opacity(isLit ? 1 : 0)
                }
                .padding(.trailing, trailing)
                .frame(height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .animation(.easeOut(duration: 0.1), value: isOver)
        .help(help)
    }
}

extension View {
    /// The words in a chip with no symbol before them, raised as a tab's title is (see
    /// `PaneTab.titleRaise`): centred by their capitals, they read low.
    @MainActor func raisedInChip() -> some View { offset(y: LightLook.now.isOneShape ? -PaneTab.titleRaise : 0) }
}

/// What's behind a filter that's in use.
struct FilterFace: View {
    var isFaint = false
    var isLit = false

    var body: some View {
        if LightLook.now.isOneShape { ChipFace(isFaint: isFaint, isLit: isLit) } else { Capsule().fill(Color.accentColor.opacity(isFaint ? 0.08 : 0.15)) }
    }
}

/// Which look is on, and what the lighter one is. Changes show at once in every window.
@MainActor final class Lightness: ObservableObject {
    static let shared = Lightness()

    /// The look as drawn. Views that would otherwise not be drawn again watch this.
    @Published private(set) var look = LightLook.lighter
    /// Sent once the look has changed, for the windows to lay themselves out again.
    let changed = PassthroughSubject<Void, Never>()
    /// Asks every window for its text at 100%.
    let wantsActualSize = PassthroughSubject<Void, Never>()

    var isOn = true { didSet { if isOn != oldValue { apply() } } }
    var chosen = LightLook.lighter { didSet { if chosen != oldValue { apply() } } }

    #if DEBUG
    // (The daily app shares these settings, but a release build never reads them.)
    private static let onKey = "light.on", lookKey = "light.look"
    /// Given for one run, for a picture of it: not kept.
    private static let given = ProcessInfo.processInfo.environment["POINT_LIGHT"]
    #endif

    private init() {
        #if DEBUG
        let saved = Self.given ?? UserDefaults.standard.string(forKey: Self.lookKey)
        if let look = saved.flatMap(LightLook.from(saved:)) { chosen = look }
        isOn = Self.given != nil || UserDefaults.standard.object(forKey: Self.onKey) == nil || UserDefaults.standard.bool(forKey: Self.onKey)
        look = isOn ? chosen : .today
        LightLook.now = look
        #endif
    }

    private func apply() {
        let next = isOn ? chosen : .today
        LightLook.now = next
        look = next
        changed.send()
        #if DEBUG
        guard Self.given == nil else { return }
        UserDefaults.standard.set(isOn, forKey: Self.onKey)
        if let data = try? JSONEncoder().encode(chosen) { UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: Self.lookKey) }
        #endif
    }
}

#if DEBUG
/// A debug build's panel for trying the lighter look: a switch between it and today's, and each
/// part of it by itself.
@MainActor enum LightnessTuner {
    private static var panel: NSPanel?

    static func show() {
        if let panel { return panel.orderFront(nil) }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 700),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Lightness"
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: TunerView(lightness: .shared))
        panel.center()
        panel.orderFront(nil)
        self.panel = panel
    }

    private struct TunerView: View {
        @ObservedObject var lightness: Lightness
        /// As ⌘+ and ⌘− leave it: the sizes here are before it.
        @AppStorage("textScale") private var textScale = 1.0

        private var look: Binding<LightLook> { Binding(get: { lightness.chosen }, set: { lightness.chosen = $0 }) }

        var body: some View {
            Form {
                Picker("Look", selection: Binding(get: { lightness.isOn }, set: { lightness.isOn = $0 })) {
                    Text("Before").tag(false)
                    Text("Lighter").tag(true)
                }
                .pickerStyle(.segmented)
                Group {
                    Section("Lists") {
                        row("Places", look.placeRow, 28, 24...36)
                        row("Notes and tags", look.noteRow, 28, 24...36)
                        Toggle("Counts beside places", isOn: look.showsPlaceCounts)
                        Toggle("Blue icons", isOn: look.colorsPlaceIcons)
                    }
                    Section("Top bar") {
                        Toggle("Slim", isOn: look.isBarSlim)
                        Picker("Tabs", selection: look.tabs) {
                            Text("Rail").tag(LightLook.Tabs.rail)
                            Text("Plain").tag(LightLook.Tabs.plain)
                            Text("Words only").tag(LightLook.Tabs.words)
                        }
                    }
                    Section("Shapes") {
                        Toggle("One shape for controls and chips", isOn: look.isOneShape)
                        Toggle("List headings have the top bar's type and line", isOn: look.listBarsLikeTop)
                    }
                    Section("Search and filters") {
                        Toggle("Grey search field", isOn: look.fillsSearchField)
                        Toggle("Grey pills behind filters", isOn: look.fillsFilters)
                    }
                    Section("Properties") {
                        tagShape("Tags under the title", look.tags)
                        Toggle("People in blue", isOn: look.colorsProperties)
                    }
                    Section("Text") {
                        if abs(textScale - 1) > 0.01 {
                            let size = lightness.chosen.textSize ?? 14
                            LabeledContent("Zoomed to \(textScale.formatted(.percent.precision(.fractionLength(0)))): \(size.formatted())-point text shows at \((size * textScale).rounded().formatted())") {
                                Button("Actual size") { lightness.wantsActualSize.send() }
                            }
                        }
                        tagShape("Tags in the text", look.textTags)
                        Picker("Lists", selection: look.bullets) {
                            Text("Dots").tag(Typography.Bullet.dot)
                            Text("Dashes").tag(Typography.Bullet.dash)
                        }
                        Toggle("Folder above the title", isOn: look.showsPath)
                        row("Title", look.titleSize, 18, 14...32)
                        row("Text", look.textSize, 14, 12...24)
                        row("Line height", look.lineHeight, 1.3, 1...1.6, step: 0.05)
                        Picker("Headings", selection: look.headings) {
                            Text("As in Settings").tag(LightLook.Headings.asSet)
                            Text("Quieter").tag(LightLook.Headings.quiet)
                            Text("One size").tag(LightLook.Headings.oneSize)
                        }
                    }
                }
                .disabled(!lightness.isOn)
                HStack {
                    Spacer()
                    Button("Reset") { lightness.chosen = .lighter }
                }
            }
            .formStyle(.grouped)
            .frame(minWidth: 340, minHeight: 300)
        }

        private func tagShape(_ title: String, _ shape: Binding<Typography.TagShape>) -> some View {
            Picker(title, selection: shape) {
                Text("Pills").tag(Typography.TagShape.pill)
                Text("Chips").tag(Typography.TagShape.chip)
                Text("Words").tag(Typography.TagShape.word)
            }
        }

        private func row(_ title: String, _ value: Binding<Double?>, _ usual: Double, _ range: ClosedRange<Double>, step: Double = 1) -> some View {
            LabeledContent(title) {
                HStack {
                    Slider(value: Binding(get: { value.wrappedValue ?? usual }, set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range)
                    Text((value.wrappedValue ?? usual).formatted(.number.precision(.fractionLength(step < 1 ? 2 : 0))))
                        .monospacedDigit()
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
    }
}
#endif
