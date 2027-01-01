import IndexKit
import SwiftUI
import VaultKit

/// Search: Point's own, not the system's `.searchable`. The bar's search field (`SearchCapsule`)
/// opens Search (`SearchLayer`) over everything, in place: its field opens out from the bar's and
/// rides up with the keyboard, and its lists (recent notes, bookmarks and searches, or results as you type)
/// fade in over the page. Nothing under it moves. With the system's field, iOS moved the field
/// from the bar to over the keyboard and took the bar out of the page's safe area as Search
/// started and ended, moving the page, and hiding that meant cuts and waits.
///
/// Search's field is focused before it starts to open, and it opens once the keyboard is on its
/// way: bringing up the keyboard holds up the main thread, where SwiftUI animates.

/// How Search opens and closes.
private enum SearchMotion {
    static let open = Animation.smooth(duration: 0.3)
    /// The field's going back into the bar's, as long as the fade out, so Search goes once
    /// both are done.
    static let close = Animation.smooth(duration: 0.4)
    /// Softer than the field's movement: longer, and the fade out easing in and out.
    static let fadeIn = Animation.easeOut(duration: 0.55)
    static let fadeOut = Animation.easeInOut(duration: 0.4)
    /// The field's height, the system's.
    static let fieldHeight: CGFloat = 48
    /// Search's field's room at each side, beside its X and over the keyboard, as the system's.
    static let margin: CGFloat = 12
    /// The room the bar leaves between its glass and an item in it.
    static let barInset: CGFloat = 5

    /// The bar's measurements, the system's, as measured from its own search field: its room
    /// at each side, its round buttons, and the space between them.
    static var barMargin: CGFloat { isIOS27 ? 27.67 : 28 }
    private static var barButton: CGFloat { isIOS27 ? 48.67 : 48 }
    /// A round button's glass in the bar.
    static var barButtonSize: CGFloat { barButton }
    private static var barGap: CGFloat { isIOS27 ? 11.33 : 12 }

    /// The width of the bar's field's contents, inside the bar's glass, filling the bar.
    static func barFieldWidth(in windowWidth: CGFloat, besides: Int) -> CGFloat {
        let glass = windowWidth - 2 * barMargin - CGFloat(besides) * (barButton + barGap)
        return max(0, glass - 2 * barInset)
    }

    /// The room inside a search field before its magnifying glass, and after it.
    static var fieldPadding: CGFloat { isIOS27 ? 12.33 : 18 }
    static var iconGap: CGFloat { isIOS27 ? 8.67 : 8 }
    /// The system's search field's colours: its magnifying glass black on iOS 27, grey before.
    static var iconColor: Color { isIOS27 ? Color(.label) : Color(.secondaryLabel) }
    static var placeholderColor: Color {
        isIOS27 ? Color(UIColor { $0.userInterfaceStyle == .dark ? .secondaryLabel : UIColor(white: 0.612, alpha: 1) })
            : Color(.secondaryLabel)
    }

    private static let isIOS27: Bool = {
        if #available(iOS 27, *) { return true }
        return false
    }()
}

/// A search field's look: the system's, a capsule of Liquid Glass with a magnifying glass. The
/// bar's and Search's are the same, so one opens out from the other. The bar's glass is the
/// bar's own, as the system's field's was; Search's is its own.
private struct SearchFieldLook<Content: View>: View {
    var glass = true
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: SearchMotion.iconGap) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(IconWeight.font))
                .imageScale(.medium)
                .foregroundStyle(SearchMotion.iconColor)
            content
        }
        // The bar puts its own room around its items, its glass's edge beyond them.
        .padding(.horizontal, glass ? SearchMotion.fieldPadding : SearchMotion.fieldPadding - SearchMotion.barInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: glass ? SearchMotion.fieldHeight : SearchMotion.fieldHeight - 2 * SearchMotion.barInset)
        .contentShape(Capsule())
        .glassEffect(glass ? .regular.interactive() : .identity, in: .capsule)
    }
}

/// Where the bar's search goes on the page showing, as each page's bar leaves room for it
/// (`SearchCapsuleRoom`): a list's field, with New note at its right if the list has it, or a
/// note's round button. Not part of `PhoneSearch`, so its changing redraws the search alone.
@MainActor
final class SearchCapsulePlace: ObservableObject {
    static let shared = SearchCapsulePlace()
    enum Kind { case field, button }
    /// New note: a tap makes a note, and a long press offers `more`, if given. On a note being
    /// read, the tools for reading (`reading`) are between it and Search.
    struct NewNote {
        let add: () -> Void
        var more: AnyView? = nil
        var reading: ReadingTools? = nil
    }
    /// What the bar has for reading, in the middle.
    struct ReadingTools {
        /// How wide each is: three, with Search and New note, fit the narrowest iPhone.
        static let width: CGFloat = 56
        let typography: () -> Void
        let notes: () -> Void
        let edit: () -> Void
    }
    struct Shown {
        /// The glass's frame in the window.
        var frame: CGRect
        var kind: Kind
        /// The room's, so a page's New note is told from another's.
        var room: UUID
        var newNote: NewNote?
    }
    /// Where it is, and which; nil when no page shown has room for it.
    @Published private(set) var shown: Shown?
    /// A note is showing, or on its way in: set as the page changes, so the field shrinks into
    /// the note's button as the bar turns into the note's, not after.
    @Published var isOnNote = false { didSet { if isOnNote != oldValue { update() } } }
    /// The note's bar is away (writing, or hidden for reading): its button goes with it.
    @Published var isNoteBarHidden = false
    private var rooms: [Shown] = []

    func set(_ id: UUID, _ kind: Kind, _ frame: CGRect, newNote: NewNote?) {
        let room = Shown(frame: frame, kind: kind, room: id, newNote: newNote)
        // (One known already keeps its turn: a page sliding away, as its room moved, took the bar
        // back from the page coming in, with its tools for reading.)
        if let index = rooms.firstIndex(where: { $0.room == id }) { rooms[index] = room } else { rooms.append(room) }
        update()
    }

    func remove(_ id: UUID) {
        rooms.removeAll { $0.room == id }
        update()
    }

    /// The room made last of the kind the page has (the page come in last's), or until it's
    /// made, the one there is.
    private func update() {
        let wanted: Kind = isOnNote ? .button : .field
        let next = rooms.last { $0.kind == wanted && !$0.frame.isEmpty } ?? rooms.last { !$0.frame.isEmpty }
        func look(_ shown: Shown?) -> [AnyHashable?] {
            [shown?.frame.debugDescription, shown?.kind == .button, shown?.newNote == nil, shown?.newNote?.reading == nil]
        }
        let moves = look(next) != look(shown)
        // Kept up to date as it is too, for New note's actions.
        if shown == nil || next == nil || !moves {
            shown = next
        } else {
            // (The tools for reading coming or going spring a little, as the bar's own buttons do.)
            let changesTools = (next?.newNote?.reading == nil) != (shown?.newNote?.reading == nil)
            withAnimation(changesTools ? .spring(duration: 0.45, bounce: 0.28) : .smooth(duration: 0.35)) { shown = next }
        }
    }
}

/// The room for search in a page's bar: empty, with no glass of the bar's. Search is drawn
/// over the bars (`SearchCapsule`), the same one on every page: as an item of each page's bar,
/// going from one page to the next the bar morphed one into the other, the field shrinking and
/// blurring and growing back, and a note's button slid in from the far side.
struct SearchCapsuleRoom: View {
    @EnvironmentObject private var search: PhoneSearch
    var kind: SearchCapsulePlace.Kind = .field
    /// New note, at the field's right.
    var newNote: SearchCapsulePlace.NewNote?
    /// How many buttons are beside the field in the bar.
    private var besides: Int { newNote == nil ? 0 : 1 }
    @State private var id = UUID()
    @State private var frame: CGRect?
    /// How wide the window was then: turned on its side, the bar does move up.
    @State private var restingWidth: CGFloat = 0

    var body: some View {
        let size = kind == .button ? SearchMotion.barButtonSize : SearchMotion.fieldHeight
        Color.clear
            .frame(width: kind == .button ? size - 2 * SearchMotion.barInset
                       : search.windowWidth > 0 ? SearchMotion.barFieldWidth(in: search.windowWidth, besides: besides) : 0,
                   height: size - 2 * SearchMotion.barInset)
            // Its height in the bar, the glass its own size there at the bar's left edge: as the
            // bar morphs going from page to page it scales its items, which shook the field, and
            // it sets items without glass of its own closer to the edge.
            .onGeometryChange(for: CGRect.self) { proxy in
                let frame = proxy.frame(in: .global)
                let width = proxy.size.width + 2 * SearchMotion.barInset
                return CGRect(x: SearchMotion.barMargin, y: frame.midY - size / 2, width: width, height: size)
            } action: { new in
                // (As the keyboard rises it takes the bar up with it, hidden for writing: the
                // buttons fade where they are, rather than going up the screen with it.)
                if let frame, new.midY < frame.midY - 1, search.windowWidth == restingWidth { return }
                frame = new
                restingWidth = search.windowWidth
                SearchCapsulePlace.shared.set(id, kind, new, newNote: newNote)
            }
            // The tools for reading come and go as it starts and stops, with the room where it was.
            .onChange(of: newNote?.reading == nil) {
                if let frame { SearchCapsulePlace.shared.set(id, kind, frame, newNote: newNote) }
            }
            .onDisappear { SearchCapsulePlace.shared.remove(id) }
            .accessibilityHidden(true)
    }
}

/// Search in the bar, at rest, where the bar leaves room for it: a list's field, or a note's
/// round button, the one shrinking into the other going from a list to a note. Tapping it opens
/// Search, from where it is. Hidden while Search is up, whose field takes its place.
struct SearchCapsule: View {
    @EnvironmentObject private var search: PhoneSearch
    @ObservedObject private var place = SearchCapsulePlace.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let shown = place.shown {
                let frame = shown.frame
                let isButton = shown.kind == .button
                let hidden = search.isShown || (isButton && place.isNoteBarHidden)
                Button {
                    search.present(from: frame)
                } label: {
                    ZStack(alignment: .leading) {
                        // The field's contents, at the field's width, cut off by the glass as it
                        // shrinks.
                        SearchFieldLook(glass: false) {
                            Text("Search")
                                // The bar's items are semibold; a search field's placeholder isn't.
                                .font(.system(.body, weight: .regular))
                                .foregroundStyle(SearchMotion.placeholderColor)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, SearchMotion.barInset)
                        .frame(width: search.windowWidth > 0 ? SearchMotion.barFieldWidth(in: search.windowWidth, besides: 1) + 2 * SearchMotion.barInset : nil)
                        .opacity(isButton ? 0 : 1)
                        // A bar button's magnifying glass, at the left, where the field's is.
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 19, weight: IconWeight.font))
                            .foregroundStyle(Color(.label))
                            .frame(width: frame.height, height: frame.height)
                            .opacity(isButton ? 1 : 0)
                    }
                    .frame(width: frame.width, height: frame.height, alignment: .leading)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .offset(x: frame.minX, y: frame.minY)
                .opacity(hidden ? 0 : 1)
                .animation(.easeInOut(duration: 0.2), value: hidden)
                .allowsHitTesting(!hidden)
                .transition(.opacity.animation(.easeInOut(duration: 0.2)))
                .accessibilityLabel("Search")
                .accessibilityAddTraits(isButton ? .isButton : .isSearchField)
                // New note, at the bar's right, the same one on every page: as items of each
                // page's bar, it blinked going from one to the next, and its glass took its look
                // from what was under it only as that scrolled (coming back from reader mode's
                // dark, it stayed dark on a light list).
                if let newNote = shown.newNote, search.windowWidth > 0 {
                    let size = SearchMotion.barButtonSize
                    let away = search.isShown || (isButton && place.isNoteBarHidden)
                    ReadingBar(tools: newNote.reading, height: size)
                        .frame(width: search.windowWidth, height: size)
                        .offset(y: frame.midY - size / 2)
                        .opacity(away ? 0 : 1)
                        .animation(.easeInOut(duration: 0.2), value: away)
                        .allowsHitTesting(!away && newNote.reading != nil)
                    NewNoteButton(newNote: newNote)
                        .frame(width: size, height: size)
                        .offset(x: search.windowWidth - SearchMotion.barMargin - size, y: frame.midY - size / 2)
                        .opacity(away ? 0 : 1)
                        .animation(.easeInOut(duration: 0.2), value: away)
                        .allowsHitTesting(!away)
                        .transition(.opacity.animation(.easeInOut(duration: 0.2)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // In the window's coordinates, as the room's frame is.
        .ignoresSafeArea()
    }
}

/// How the system's bar brings a button into a group: from a blur, as the glass widens for it.
private struct ComesIntoFocus: ViewModifier {
    let isAway: Bool

    func body(content: Content) -> some View {
        content.blur(radius: isAway ? 7 : 0).scaleEffect(isAway ? 0.6 : 1).opacity(isAway ? 0 : 1)
    }
}

/// The tools for an article being read, in the middle of the bar, between Search and New note:
/// the typography, your notes and Edit. (The rest are first in the note's menu.)
///
/// Always there, out of sight with nothing to read: glass added as a page slid in came from the
/// top of the screen down to its place.
private struct ReadingBar: View {
    let tools: SearchCapsulePlace.ReadingTools?
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            tool("Typography", "textformat.size") { tools?.typography() }
            tool("Your notes", "note.text") { tools?.notes() }
            tool("Edit", "pencil") { tools?.edit() }
        }
        .padding(.horizontal, 6)
        .frame(height: height)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .modifier(ComesIntoFocus(isAway: tools == nil))
        .accessibilityHidden(tools == nil)
    }

    private func tool(_ name: String, _ symbol: String, act: @escaping () -> Void) -> some View {
        Button(action: act) { BarFace(symbol: symbol, width: SearchCapsulePlace.ReadingTools.width) }
            .accessibilityLabel(name)
    }
}

/// New note: a round glass button, as the bar's own; a tap makes a note, and a long press
/// offers the kinds, if any.
private struct NewNoteButton: View {
    let newNote: SearchCapsulePlace.NewNote

    var body: some View {
        // (A menu even with nothing in it, on a note: as a button there and a menu on a list,
        // it was two, one fading out as the other slid in.)
        Menu { newNote.more } label: { BarFace(symbol: "square.and.pencil", raised: 2) } primaryAction: { newNote.add() }
            .menuOrder(.fixed)
            .accessibilityLabel("New note")
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// A button's symbol in the bar. `raised`: New note's, whose pencil sticks out of the top, leaves
/// its square low.
private struct BarFace: View {
    let symbol: String
    var width: CGFloat?
    var raised: CGFloat = 0

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: IconWeight.font))
            .foregroundStyle(Color(.label))
            .offset(y: -raised)
            .frame(width: width ?? SearchMotion.barButtonSize, height: SearchMotion.barButtonSize)
            .contentShape(Rectangle())
    }
}

/// Search, over the whole app while it's up. Watches search alone, so typing redraws only this.
struct SearchLayerHost: View {
    @EnvironmentObject private var search: PhoneSearch

    var body: some View {
        ZStack {
            if search.isShown { SearchLayer() }
        }
        // The window's size, while empty too (it takes no touches then).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Touches go through to the app: a UIKit view in SwiftUI takes them otherwise.
        .background { WindowFinder().allowsHitTesting(false) }
        // The window's width, for the bar's field.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { search.windowWidth = $0 }
    }
}

/// Search's field, its X, and its lists, opening out from the bar's field and closing back
/// into it.
private struct SearchLayer: View {
    @EnvironmentObject private var store: PhoneStore
    @EnvironmentObject private var search: PhoneSearch
    @State private var expanded = false
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let origin = geometry.frame(in: .global).origin
            // The keyboard is up when it's in the safe area's bottom.
            let keyboardUp = insets.bottom > 100
            // The screen's width and height.
            let width = origin.x + geometry.size.width + insets.trailing
            let height = keyboardUp ? 0 : origin.y + geometry.size.height + insets.bottom
            let from = search.from ?? defaultFrame(width: width, height: height)
            ZStack(alignment: .bottom) {
                SearchList(close: close)
                    .opacity(expanded ? 1 : 0)
                    // The page's own background, under the status bar too.
                    .background(Color(.systemGroupedBackground).opacity(expanded ? 1 : 0).ignoresSafeArea())
                    // The fade, longer than the field's movement going in, so it's gentle.
                    .animation(expanded ? SearchMotion.fadeIn : SearchMotion.fadeOut, value: expanded)
                HStack(spacing: expanded ? SearchMotion.margin : 0) {
                    field
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.body.weight(IconWeight.font))
                            .imageScale(.large)
                            .frame(width: SearchMotion.fieldHeight, height: SearchMotion.fieldHeight)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .scaleEffect(expanded ? 1 : 0.2)
                    .frame(width: expanded ? SearchMotion.fieldHeight : 0)
                    .opacity(expanded ? 1 : 0)
                    .accessibilityLabel("Close search")
                }
                .padding(.leading, expanded ? SearchMotion.margin : from.minX - origin.x)
                .padding(.trailing, expanded ? SearchMotion.margin : width - from.maxX - insets.trailing)
                // At rest, where the bar's field is, measured from the safe area's bottom (the
                // keyboard's top when it's up); with the keyboard, just above it.
                .offset(y: keyboardUp ? -SearchMotion.margin : from.maxY - (origin.y + geometry.size.height))
                .opacity(search.from == nil && !expanded ? 0 : 1)
            }
        }
        .onAppear(perform: open)
        // The keyboard is about to move: its work is done, and its animation committed.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            DispatchQueue.main.async { expand() }
        }
    }

    private var field: some View {
        SearchFieldLook {
            TextField("Search", text: $search.text, prompt: Text("Search").foregroundStyle(SearchMotion.placeholderColor))
                .focused($focused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .onSubmit { focused = false }
            if !search.text.isEmpty {
                Button {
                    search.text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
    }

    /// Where the field is at rest when Search opens from elsewhere (a note's map): full width,
    /// where the bar is. It fades in there instead.
    private func defaultFrame(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: SearchMotion.margin, y: height - 28 - SearchMotion.fieldHeight,
               width: width - 3 * SearchMotion.margin - SearchMotion.fieldHeight, height: SearchMotion.fieldHeight)
    }

    /// The keyboard first, then Search's movement. SwiftUI animates on the main thread, and
    /// bringing up the keyboard holds the main thread up (about 150 ms on an iPhone 13): begun
    /// first, the fade and the field stopped part way while it did, and jumped on. So Search
    /// waits, looking just like the bar, until the keyboard has done that work, and then the
    /// field, the fade and the keyboard all move together.
    private func open() {
        focused = true
        // Without a keyboard to wait for (a hardware keyboard), not for long.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { expand() }
    }

    private func expand() {
        guard !expanded, search.isShown else { return }
        withAnimation(SearchMotion.open) { expanded = true }
    }

    private func close() {
        focused = false
        withAnimation(SearchMotion.close) {
            expanded = false
        } completion: {
            search.isShown = false
            search.text = ""
        }
    }
}

/// Finds the app's window, for the keyboard's warm-up.
private struct WindowFinder: UIViewRepresentable {
    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: FinderView, context: Context) {}

    final class FinderView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { KeyboardWarmUp.soon(in: window) }
        }
    }
}

/// The keyboard, loaded once, out of sight, soon after launch: the first time it's needed, iOS
/// loads it then, and Search took far longer to open the first time than after.
@MainActor private enum KeyboardWarmUp {
    private static var done = false

    static func soon(in window: UIWindow) {
        guard !done else { return }
        done = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak window] in
            guard let window, UIApplication.shared.applicationState == .active,
                  !window.containsFirstResponder else { return }
            let field = UITextField(frame: CGRect(x: -100, y: -100, width: 10, height: 10))
            field.alpha = 0
            field.autocorrectionType = .no
            window.addSubview(field)
            // Taken away again before the keyboard can be drawn.
            field.becomeFirstResponder()
            field.resignFirstResponder()
            field.removeFromSuperview()
        }
    }
}

private extension UIView {
    var containsFirstResponder: Bool { isFirstResponder || subviews.contains { $0.containsFirstResponder } }
}

/// Search's lists. Grouped, on the page's own background, as the lists below it are.
private struct SearchList: View {
    @EnvironmentObject private var store: PhoneStore
    @EnvironmentObject private var search: PhoneSearch
    let close: () -> Void

    private var query: String { search.text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        List {
            if query.isEmpty {
                lists
            } else {
                results
            }
        }
        .scrollDismissesKeyboard(.immediately)
        // Room for the search field, over the keyboard.
        .contentMargins(.bottom, 72, for: .scrollContent)
    }

    /// Before typing: the notes last opened, then bookmarks, for going straight between them,
    /// then recent searches, to run again. The note showing isn't offered.
    @ViewBuilder private var lists: some View {
        let showing = search.noteShowing
        let recent = store.recentlyOpened(limit: 6, excluding: showing)
        if !recent.isEmpty {
            Section("Recent notes") {
                ForEach(recent) { note in row(note.id) { NoteRow(title: note.title, detail: store.detail(of: note)) } }
            }
        }
        let bookmarks = store.bookmarks.filter { $0.path != showing }.compactMap { bookmark in
            store.note(bookmark.path).map { (note: $0, title: bookmark.title) }
        }
        if !bookmarks.isEmpty {
            Section("Bookmarks") {
                ForEach(bookmarks, id: \.note.id) { bookmark in
                    row(bookmark.note.id) { Label(bookmark.title ?? bookmark.note.title, systemImage: "bookmark") }
                }
            }
        }
        let searches = store.recentSearches(limit: 5)
        if !searches.isEmpty {
            Section("Recent searches") {
                ForEach(searches, id: \.self) { query in
                    Button { search.text = query } label: {
                        Label(query, systemImage: "magnifyingglass")
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        if let results = search.results {
            Section {
                ForEach(results) { result in row(result.id, searchedFor: query, foundAt: result.matchedTitle ? nil : result.snippet.flatMap(SearchPlace.init(snippet:))) { SearchRow(result: result) } }
            }
            if results.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
            }
        }
    }

    /// A note to open, found by searching for `query` if given (search learns from it), and
    /// opened at `place` if its text is where it was found.
    private func row<Label: View>(_ id: Note.ID, searchedFor query: String? = nil, foundAt place: SearchPlace? = nil, @ViewBuilder label: () -> Label) -> some View {
        Button {
            if let query, !query.trimmingCharacters(in: .whitespaces).isEmpty { store.resultPicked(id, for: query) }
            if let place { store.open(id, at: place) } else { store.linkedRoute = .note(id) }
            close()
        } label: { label() }
            .foregroundStyle(.primary)
    }
}

/// A search result: its title, and the matching text with the matches in bold.
private struct SearchRow: View {
    let result: SearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.title)
                .fontWeight(result.matchedTitle ? .semibold : .regular)
            if let snippet = result.snippet {
                // On as few lines as it fits: a line break in the note would leave a line empty.
                Text(Self.marked(snippet.split(whereSeparator: \.isNewline).joined(separator: " ")))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    /// The snippet with each match (between `SearchResult.matchStart` and `matchEnd`) bold.
    static func marked(_ snippet: String) -> AttributedString {
        var result = AttributedString()
        var bold = false
        var run = ""
        func flush() {
            var part = AttributedString(run)
            if bold { part.inlinePresentationIntent = .stronglyEmphasized }
            result += part
            run = ""
        }
        for character in snippet {
            if character == SearchResult.matchStart || character == SearchResult.matchEnd {
                flush()
                bold = character == SearchResult.matchStart
            } else {
                run.append(character)
            }
        }
        flush()
        return result
    }
}
