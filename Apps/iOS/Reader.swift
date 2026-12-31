import ClipKit
import EditorKit
import SwiftUI
import VaultKit

/// How notes are set for reading (see plan/reader-mode.md): chosen in the Aa menu, kept on the
/// phone, the same for every note.
struct ReaderSettings: Codable, Equatable {
    /// The body's size in points, at the phone's standard text size.
    var size: Double = 18
    var isSerif = true
    var page: Page = .system
    /// The space a line takes, as a multiple of the type's size.
    var lineHeight: Double = 1.3
    /// The space either side of the text, in points.
    var margin: Double = 18
    /// Which standard the settings were kept under: 2 since the standard was set a step tighter.
    var standard = 2

    static let sizes = 14.0...28.0
    static let lineHeights = 1.2...1.8
    static let margins = 12.0...48.0

    init() {}

    /// Settings kept before line height and margins came in still read, with those as standard;
    /// kept under the first standard (19 points, lines 1.4, margins 24), whatever was still as
    /// standard then takes today's.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let first = (try values.decodeIfPresent(Int.self, forKey: .standard) ?? 1) < 2
        func kept(_ key: CodingKeys, was old: Double, now: Double) throws -> Double {
            guard let value = try values.decodeIfPresent(Double.self, forKey: key) else { return now }
            return first && abs(value - old) < 0.001 ? now : value
        }
        size = try kept(.size, was: 19, now: size)
        isSerif = try values.decodeIfPresent(Bool.self, forKey: .isSerif) ?? isSerif
        page = try values.decodeIfPresent(Page.self, forKey: .page) ?? page
        lineHeight = try kept(.lineHeight, was: 1.4, now: lineHeight)
        margin = try kept(.margin, was: 24, now: margin)
    }

    enum Page: String, Codable, CaseIterable, Identifiable {
        case system, paper, sepia, night

        var id: String { rawValue }
        var name: String {
            switch self {
            case .system: "Automatic"
            case .paper: "Paper"
            case .sepia: "Sepia"
            case .night: "Night"
            }
        }

        /// The page's colour; the system's own for Automatic.
        var background: UIColor {
            switch self {
            case .system: .systemBackground
            case .paper: UIColor(red: 0.988, green: 0.980, blue: 0.965, alpha: 1)
            case .sepia: UIColor(red: 0.957, green: 0.925, blue: 0.851, alpha: 1)
            case .night: UIColor(red: 0.071, green: 0.071, blue: 0.078, alpha: 1)
            }
        }

        /// Light or dark text on it, whatever the phone's set to; Automatic follows the phone.
        var style: UIUserInterfaceStyle {
            switch self {
            case .system: .unspecified
            case .paper, .sepia: .light
            case .night: .dark
            }
        }
    }

    /// The type for reading: the body at the chosen size, lines as far apart as chosen,
    /// headings a little smaller against it than when writing.
    @MainActor var typography: Typography {
        var typography = PhoneTextView.standardTypography
        typography.bodySize = size
        typography.lineHeight = lineHeight
        typography.headings[0].size = 1.3
        typography.headings[1].size = 1.15
        return typography
    }
}

/// The Aa menu: text size, serif or sans, line spacing, margins, and the page's colour.
struct ReaderControls: View {
    @Binding var settings: ReaderSettings

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 0) {
                Button("Smaller", systemImage: "textformat.size.smaller") { settings.size -= 1 }
                    .disabled(settings.size <= ReaderSettings.sizes.lowerBound)
                    .frame(maxWidth: .infinity)
                Divider().frame(height: 24)
                Button("Larger", systemImage: "textformat.size.larger") { settings.size += 1 }
                    .disabled(settings.size >= ReaderSettings.sizes.upperBound)
                    .frame(maxWidth: .infinity)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            Picker("Font", selection: $settings.isSerif) {
                Text("Serif").font(.system(.body, design: .serif)).tag(true)
                Text("Sans").tag(false)
            }
            .pickerStyle(.segmented)
            VStack(spacing: 10) {
                stepper("Line spacing", value: $settings.lineHeight, by: 0.1, in: ReaderSettings.lineHeights)
                stepper("Margins", value: $settings.margin, by: 6, in: ReaderSettings.margins)
            }
            HStack(spacing: 14) {
                ForEach(ReaderSettings.Page.allCases) { page in
                    Button {
                        settings.page = page
                    } label: {
                        swatch(page)
                    }
                    .accessibilityLabel(page.name)
                    .accessibilityAddTraits(settings.page == page ? .isSelected : [])
                }
            }
        }
        .padding(20)
        .frame(width: 290)
        // Light or dark as the page is.
        .preferredColorScheme(settings.page.style == .dark ? .dark : settings.page.style == .light ? .light : nil)
        .presentationCompactAdaptation(.popover)
    }

    /// A setting stepped up and down, by `step`, within `range`.
    private func stepper(_ title: String, value: Binding<Double>, by step: Double, in range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 0) {
                Button("Less", systemImage: "minus") {
                    value.wrappedValue = max(range.lowerBound, ((value.wrappedValue - step) * 100).rounded() / 100)
                }
                .disabled(value.wrappedValue <= range.lowerBound + 0.001)
                .frame(width: 44, height: 32)
                Divider().frame(height: 18)
                Button("More", systemImage: "plus") {
                    value.wrappedValue = min(range.upperBound, ((value.wrappedValue + step) * 100).rounded() / 100)
                }
                .disabled(value.wrappedValue >= range.upperBound - 0.001)
                .frame(width: 44, height: 32)
            }
            .labelStyle(.iconOnly)
            .background(Color.secondary.opacity(0.12), in: .capsule)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
    }

    /// A page colour as a circle, ringed when chosen; Automatic half light, half dark.
    private func swatch(_ page: ReaderSettings.Page) -> some View {
        let chosen = settings.page == page
        return ZStack {
            if page == .system {
                Circle().fill(Color.white)
                Circle().trim(from: 0.25, to: 0.75).fill(Color.black).rotationEffect(.degrees(-90))
            } else {
                Circle().fill(Color(uiColor: page.background))
            }
            Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1)
        }
        .frame(width: 40, height: 40)
        .padding(3)
        .overlay(Circle().strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 2))
    }
}

/// In the bar while reading: how far through, and how long is left.
struct ReadingProgress: View {
    /// What's being read: its title, once the bars come back partway through, is otherwise
    /// scrolled away.
    var title: String = ""
    let progress: Double
    let minutesLeft: Int

    var body: some View {
        VStack(spacing: 3) {
            if !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 220)
            }
            HStack(spacing: 6) {
                ProgressView(value: min(max(progress, 0), 1))
                    .frame(width: title.isEmpty ? 110 : 70)
                    .tint(.secondary)
                Text(minutesLeft == 0 ? "Finished" : "\(minutesLeft) min left")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Your notes on a clip, in a sheet: only what's between its properties and the marker, in the
/// usual editor. Half height to start, so the article stays readable (and scrolls) behind it.
struct NotesSheet: View {
    @ObservedObject var session: NoteSession
    @Environment(\.dismiss) private var dismiss
    /// Full height from the start, as the keyboard comes with it: opened at half, it had nearly
    /// stopped there when the keyboard pushed it on up.
    @State private var height = PresentationDetent.large

    var body: some View {
        NavigationStack {
            NotesEditor(text: session.notesToEdit, session: session)
                .ignoresSafeArea(.container, edges: .bottom)
                .navigationTitle("Your notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        HighlightsMenu(session: session) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .buttonStyle(.glassProminent)
                            .tint(.blue)
                    }
                }
        }
        .presentationDetents([.medium, .large], selection: $height)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        // The keyboard put away, half the screen, with the article above to read.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in height = .medium }
    }
}

/// The article's highlights, in order: choosing one closes the sheet and goes to it. They're
/// found off the main thread, as it means reading the whole article, which held up the sheet
/// as it rose.
private struct HighlightsMenu: View {
    @ObservedObject var session: NoteSession
    let close: () -> Void
    /// Their words, as the menu shows them; nil until they're found.
    @State private var names: [String]?

    var body: some View {
        Menu("Highlights", systemImage: "highlighter") {
            if let names, names.isEmpty {
                Text("No highlights yet. Select text in the article, then choose Highlight.")
            }
            ForEach(Array((names ?? []).enumerated()), id: \.offset) { index, name in
                Button(name) {
                    // (Found again, as the text may have moved since.)
                    let highlights = session.highlights
                    guard highlights.indices.contains(index) else { return }
                    close()
                    // Once the sheet's out of the way.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { session.go(to: highlights[index].range) }
                }
            }
        }
        .task(id: session.savedText) {
            let text = session.savedText
            let found = await Task.detached(priority: .userInitiated) { NoteSession.highlights(in: text).map { Self.shortened($0.text) } }.value
            if !Task.isCancelled { names = found }
        }
    }

    /// The highlight's words, Markdown left out, short enough for a menu.
    nonisolated static func shortened(_ text: String) -> String {
        let plain = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`~]"#, with: "", options: .regularExpression)
        return plain.count > 80 ? String(plain.prefix(80)).trimmingCharacters(in: .whitespaces) + "…" : plain
    }
}

/// The editor in the notes sheet, with the format bar, the cursor at the end.
private struct NotesEditor: UIViewRepresentable {
    let text: String
    let session: NoteSession

    func makeUIView(context: Context) -> NotesHolder {
        let textView = PhoneTextView()
        textView.accessibilityLabel = "Your notes"
        textView.typography = session.store.typography
        textView.listHighlights = session.store.listHighlights
        let bar = FormatBar(textView: textView)
        bar.linkText = { [weak session] in session?.store.linkText(forTitle: $0) ?? $0 }
        bar.personLinkText = { [weak session] in session?.store.linkText(forPerson: $0) ?? $0 }
        textView.inputAccessoryView = bar
        textView.onCompletionChange = { [weak bar, weak session] completion in
            bar?.show(completion, choices: completion.flatMap { session?.choices(for: $0) } ?? [])
        }
        textView.onTextChange = { [weak session] in session?.notesChanged($0) }
        textView.onOpenLink = { [weak session] in session?.open($0) }
        textView.load(text)
        session.notesView = textView
        return NotesHolder(textView)
    }

    func updateUIView(_ holder: NotesHolder, context: Context) {}

    /// Starts writing as the sheet comes in, not a moment after, so the keyboard rises with it.
    final class NotesHolder: UIView {
        private let textView: PhoneTextView
        private var hasStarted = false

        init(_ textView: PhoneTextView) {
            self.textView = textView
            super.init(frame: .zero)
            textView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(textView)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !hasStarted else { return }
            hasStarted = true
            textView.placeCursor(at: (textView.text as NSString).length)
            textView.becomeFirstResponder()
        }
    }
}
