import AppKit
import EditorKit
import SwiftUI
import VaultKit

/// One side of the window: its top bar above the current tab's note, or for an empty tab, a
/// start page. From macOS 26 the note scrolls up beneath the bar, which has no background of
/// its own: the note blurs what's under it (see `BarEdgeScrollView`).
struct PaneView: View {
    @EnvironmentObject private var model: VaultModel
    let paneID: VaultModel.NotePane.ID
    /// Below the split's other side, so its bar isn't in the window's title bar.
    var isBelow = false
    /// Where a tab dragged over the page would go.
    @State private var dropZone: PaneDropZone?
    /// This side's width, so the links panel leaves the note room.
    @State private var paneWidth: CGFloat = 0

    @AppStorage(LinksPlacement.key) private var linksPlacement = LinksPlacement.defaultValue
    @ObservedObject private var widths = Widths.shared
    /// For your notes beside a clip being read.
    @ObservedObject private var reader = Reader.shared
    /// The note being read here, once loaded: its notes panel edits it.
    @State private var readerNotes: ReaderNotesSession?
    /// Whether your notes show beside the note: kept as it was while a note opening hasn't
    /// loaded, so moving from clip to clip the panel stays where it is.
    @State private var showsReaderNotes = false

    var body: some View {
        if let index = model.paneIndex(paneID) {
            let pane = model.panes[index]
            let marginFits = self.marginFits(pane)
            let marginNote = marginFits && model.showsMargin(inPane: paneID) ? model.note(pane.tab.noteID) : nil
            // The margin is part of the page, under the side's top bar with the note; your
            // notes beside a clip are a panel beside it, making the side narrower, bar and all.
            HStack(spacing: 0) {
                if #available(macOS 26, *) {
                    pageWithMargin(pane, index: index, underBar: TopBar.cover(for: pane, in: model), marginNote: marginNote, marginFits: marginFits)
                        .overlay(alignment: .top) { PaneTabBar(pane: pane, paneIndex: index) }
                } else {
                    VStack(spacing: 0) {
                        PaneTabBar(pane: pane, paneIndex: index)
                        pageWithMargin(pane, index: index, underBar: 0, marginNote: marginNote, marginFits: marginFits)
                    }
                }
                // Your notes, while reading: as the related notes, beside the side.
                if showsReaderNotes {
                    ReaderNotesSidePanel(session: readerNotes?.session, roomBeside: paneWidth)
                        .transition(.move(edge: .trailing))
                }
            }
            .onPreferenceChange(ReaderNotesSessionKey.self) { readerNotes = $0 }
            // Whether the margin has room beside the text, for what shows and hides it; and
            // once it has, or another note's here, it's no longer over the note.
            // (By side too: merging a split puts a new one in this view, with the same room.)
            .onChange(of: MarginRoomKey(pane: paneID, fits: marginFits), initial: true) { old, new in
                if old.pane != new.pane { model.sidesWithMarginRoom.remove(old.pane) }
                if new.fits { model.sidesWithMarginRoom.insert(new.pane) } else { model.sidesWithMarginRoom.remove(new.pane) }
                if new.fits, model.marginOverNote == new.pane { model.marginOverNote = nil }
            }
            .onChange(of: [pane.tab.id.uuidString, pane.tab.noteID ?? ""]) {
                if model.marginOverNote == paneID { model.marginOverNote = nil }
            }
            .onAppear { if let shows = readerNotesDecision(pane) { showsReaderNotes = shows } }
            .onChange(of: readerNotesDecision(pane)) { _, decision in if let shows = decision { showsReaderNotes = shows } }
            .clipped()
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear {
                        paneWidth = geometry.size.width
                        model.paneFrames[paneID] = geometry.frame(in: .global)
                    }
                    .onChange(of: geometry.size.width) { _, width in paneWidth = width }
                    .onChange(of: geometry.frame(in: .global)) { _, frame in model.paneFrames[paneID] = frame }
                    // Another side in the same place, as when the last session's tabs come back.
                    .onChange(of: paneID) { _, paneID in model.paneFrames[paneID] = geometry.frame(in: .global) }
            })
            .animation(SidePanel.animation, value: showsReaderNotes)
            #if DEBUG
            .onChange(of: showsReaderNotes) { _, shows in Trace.mark("reader notes panel \(shows ? "shown" : "hidden")") }
            #endif
        }
    }

    /// A side, and whether the margin has room in it.
    private struct MarginRoomKey: Equatable {
        let pane: VaultModel.NotePane.ID
        let fits: Bool
    }

    /// Whether this side has room for the note's margin beside its text, no narrower than
    /// `Widths.narrowestText`: only for a note, and not while your notes on a clip show beside it.
    private func marginFits(_ pane: VaultModel.NotePane) -> Bool {
        linksPlacement == .margin && !showsReaderNotes && paneWidth > 0
            && widths.marginFits(in: paneWidth) && model.note(pane.tab.noteID) != nil
    }

    /// The page, with the note's margin over its right if it shows (see `RelatedMargin`). The
    /// editor is told: to keep its text clear of it, the text and margin centred together; and
    /// whether the margin fits, so the readout under its properties shows or hides the margin
    /// rather than opening the list over the note.
    private func pageWithMargin(_ pane: VaultModel.NotePane, index: Int, underBar: CGFloat, marginNote: Note?, marginFits: Bool) -> some View {
        let connections = marginNote.map { model.connections(for: $0) }
        return MarginRoom(content: connections?.marginContent ?? .none) { hasContent in
            let reserve = connections != nil && hasContent ? RelatedMargin.reserve : 0
            // The room either side of the text and margin together, as the editor works it out;
            // the same while the margin fades out, so it goes from where it was.
            let side = max(RelatedMargin.minimumSide, ((paneWidth - RelatedMargin.reserve - CGFloat(model.store.textColumnWidth)) / 2).rounded())
            page(pane, index: index, underBar: underBar)
                .environment(\.marginFits, marginFits)
                .environment(\.marginReserve, reserve)
                .overlay { MarginPanel(connections: connections, paneID: paneID, edgeInset: side) }
                .overlay {
                    MarginOverNote(connections: linksPlacement == .off || marginFits ? nil : model.note(pane.tab.noteID).map(model.connections(for:)), paneID: paneID)
                }
        }
    }

    /// Whether your notes show beside the note: while it's read, unless they're hidden. Nil for
    /// a note not yet loaded, which may or may not be read.
    private func readerNotesDecision(_ pane: VaultModel.NotePane) -> Bool? {
        guard reader.showsNotes, let id = pane.tab.noteID, model.note(id) != nil,
              !model.showsMarkdown(inPane: paneID) else { return false }
        guard reader.loaded.contains(id) else { return nil }
        return reader.isReading(id, showsMarkdown: false)
    }

    /// The note or start page. `underBar` is how much of it the top bar covers: the note's
    /// scroll view runs up beneath the bar (and is inset to match), anything else starts
    /// below it.
    private func page(_ pane: VaultModel.NotePane, index: Int, underBar: CGFloat) -> some View {
                // A stack, not a Group: a Group's modifiers go to each of its children, so the
                // top bar laid over the page went with the note, and was made afresh (its tabs'
                // scrolling and all) every time the note changed.
                ZStack {
                    if let note = model.shownNote(pane.tab.noteID) {
                        NoteEditor(note: note, model: model, paneID: paneID, tabID: pane.tab.id, offersTemplates: note.id == model.freshNoteID)
                            .environment(\.topBarCover, underBar)
                            .environment(\.isBelowOtherSide, isBelow)
                            .id(paneID.uuidString + model.editorID(of: note.id))
                    } else if let tag = model.shownTag(pane.tab.noteID) {
                        TagPage(model: model, store: model.store, tag: tag, paneID: paneID, underBar: underBar)
                            .id(paneID.uuidString + tag.lowercased())
                    } else if Subject(pageID: pane.tab.noteID) != nil {
                        // A person's page, until it's known whether they've a note.
                        Color.clear
                    } else if let image = model.store.image(pane.tab.noteID) {
                        ImageViewer(image: image)
                            .padding(.top, underBar)
                            .id(paneID.uuidString + image.path)
                    } else {
                        // An empty tab is a start page: search, recent notes, and browsing folders.
                        CommandPalette(isPage: true, paneID: paneID)
                            .padding(.top, underBar)
                            .id(pane.tab.id) // A fresh page for each tab.
                    }
                }
                // A tab dragged onto one half of the page splits the window; onto the other
                // side's page, it moves there.
                .overlay { PaneDropHighlight(zone: dropZone, isStacked: model.stacksSplit) }
                .background(TabDropArea { id, point, size in
                    dropZone = id.flatMap { PaneDropZone(tab: $0, overPane: index, at: point, in: size, model: model) }
                    return dropZone != nil
                } drop: { id, point, size in
                    dropZone = nil
                    guard let zone = PaneDropZone(tab: id, overPane: index, at: point, in: size, model: model) else { return false }
                    zone.drop(id, onPane: index, in: model)
                    return true
                })
    }
}

extension EnvironmentValues {
    /// How much of a note's page the see-through top bars cover.
    @Entry var topBarCover: CGFloat = 0
    /// Whether the note is in a split's lower side, away from the window's title bar.
    @Entry var isBelowOtherSide = false
    /// Whether the note's side has room for its margin (see `RelatedMargin`).
    @Entry var marginFits = false
    /// The room the note's text keeps clear at its right for the margin.
    @Entry var marginReserve: CGFloat = 0
}

/// The right side of a split, in a view of its own (so a layer of its own), which slides in
/// as the split opens: from the window's edge, or from where its note was.
struct SlidingSide<Content: View>: NSViewRepresentable {
    let slideOffset: CGFloat?
    /// Below the other side, not beside it.
    let isStacked: Bool
    let content: Content

    func makeNSView(context: Context) -> SideHostingView {
        let view = SideHostingView(rootView: AnyView(content))
        view.sizingOptions = []
        // Placed by the split, not inset for the title bar (the side draws its own bar there).
        if #available(macOS 13.3, *) { view.safeAreaRegions = [] }
        view.wantsLayer = true
        view.slideOffset = slideOffset
        view.isStacked = isStacked
        return view
    }

    func updateNSView(_ view: SideHostingView, context: Context) {
        view.rootView = AnyView(content)
        view.isStacked = isStacked
    }
}

/// Starts its slide once it has its size, before it's first drawn. Draws the dividing line
/// at its leading edge (its top, below the other side), so the line slides in with it: a layer above everything in it (drawn
/// by SwiftUI, the line went under the note's editor).
final class SideHostingView: NSHostingView<AnyView> {
    var slideOffset: CGFloat?
    var isStacked = false { didSet { if isStacked != oldValue { needsLayout = true } } }
    private let line: CALayer = {
        let line = CALayer()
        line.zPosition = 1000
        return line
    }()

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        colorLine()
    }

    private func colorLine() {
        effectiveAppearance.performAsCurrentDrawingAppearance { line.backgroundColor = NSColor.separatorColor.cgColor }
    }

    override func layout() {
        super.layout()
        if let layer, line.superlayer !== layer {
            layer.addSublayer(line)
            colorLine()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let top = layer?.isGeometryFlipped == true || isFlipped ? 0 : bounds.height - 1
        line.frame = isStacked ? NSRect(x: 0, y: top, width: bounds.width, height: 1) : NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        CATransaction.commit()
        guard let offset = slideOffset, bounds.width > 0, let layer else { return }
        slideOffset = nil
        if abs(offset) > 1 { layer.add(SidebarSplitController.slide(from: offset), forKey: "splitOpened") }
    }
}

/// Two views side by side with a divider to drag between them, or one above the other where
/// they'd be too narrow (`stacks`). Unlike HSplitView, it
/// takes only the width it's offered, so it never squeezes the sidebar.
struct SideBySide<Main: View, Side: View>: View {
    let main: Main
    private let side: (_ isStacked: Bool) -> Side
    /// How much of the width the left side gets.
    @AppStorage private var fraction: Double
    /// And of the height, the top one.
    @AppStorage private var heightFraction: Double
    /// The narrowest each side can be.
    private let minimumWidths: (main: CGFloat, side: CGFloat)
    /// False for the left side alone, filling the width: the same view as when there are two,
    /// so the left side's views stay as they are when the right side closes.
    private let showsSide: Bool
    /// The side draws the dividing line at its leading edge (so the line moves with it, as the
    /// notes' right side slides in); here there's only the grip to drag.
    private let sideDrawsDivider: Bool
    /// Whether they go one above the other, in a width.
    private let stacks: (CGFloat) -> Bool
    /// The least height of each, one above the other.
    private static var minimumHeights: (main: CGFloat, side: CGFloat) { (150, 150) }
    /// The left side's width when the divider was picked up.
    @State private var dragStart: CGFloat = 0

    /// Kept as a fraction of the width under `key` (`fraction` until dragged), so each side
    /// keeps its share as the whole grows or shrinks.
    init(key: String = "sideBySideFraction", fraction: Double = 0.5, minimumWidths: (main: CGFloat, side: CGFloat) = (240, 240),
         showsSide: Bool = true, sideDrawsDivider: Bool = false, stacks: @escaping (CGFloat) -> Bool = { _ in false }, @ViewBuilder main: () -> Main, @ViewBuilder side: @escaping (_ isStacked: Bool) -> Side) {
        self.main = main()
        self.side = side
        _fraction = AppStorage(wrappedValue: fraction, key)
        _heightFraction = AppStorage(wrappedValue: 0.5, key + "Stacked")
        self.stacks = stacks
        self.minimumWidths = minimumWidths
        self.showsSide = showsSide
        self.sideDrawsDivider = sideDrawsDivider
    }

    var body: some View {
        GeometryReader { geometry in
            let isStacked = stacks(geometry.size.width)
            // Along the way they're laid out: across, or down.
            let length = isStacked ? geometry.size.height : geometry.size.width
            let minimums = isStacked ? Self.minimumHeights : minimumWidths
            let mainLength = showsSide ? Self.clamp(length * (isStacked ? heightFraction : fraction), in: length, minimumWidths: minimums) : length
            // One layout for both, so the views stay as they are as it changes from one to the other.
            let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                main
                    .frame(width: isStacked ? geometry.size.width : mainLength, height: isStacked ? mainLength : geometry.size.height)
                if showsSide {
                    // The line (unless the side draws it, so it moves with the side).
                    Divider()
                        .opacity(sideDrawsDivider ? 0 : 1)
                        .frame(width: sideDrawsDivider ? 0 : nil, height: sideDrawsDivider ? 0 : nil)
                    side(isStacked)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // The grip, over the line and either side of it, above everything (an AppKit view,
            // so the editors either side don't take the pointer, as they did from a SwiftUI one).
            .overlay(alignment: .topLeading) {
                if showsSide {
                    ResizeGripView(isAcross: isStacked) { distance, isStart in
                        if isStart { dragStart = mainLength }
                        guard length > 0 else { return }
                        let share = Self.clamp(dragStart + distance, in: length, minimumWidths: minimums) / length
                        if isStacked { heightFraction = share } else { fraction = share }
                    }
                    .frame(width: isStacked ? geometry.size.width : ResizeGrip.width, height: isStacked ? ResizeGrip.width : geometry.size.height)
                    .offset(x: isStacked ? 0 : mainLength - ResizeGrip.width / 2, y: isStacked ? mainLength - ResizeGrip.width / 2 : 0)
                }
            }
        }
    }

    /// The left side's width in a split of the notes (as last dragged).
    static func mainWidth(in width: CGFloat, minimumWidths: (main: CGFloat, side: CGFloat)) -> CGFloat {
        let fraction = UserDefaults.standard.object(forKey: "sideBySideFraction") as? Double ?? 0.5
        return clamp(width * fraction, in: width, minimumWidths: minimumWidths)
    }

    private static func clamp(_ x: CGFloat, in width: CGFloat, minimumWidths: (main: CGFloat, side: CGFloat)) -> CGFloat {
        let total = minimumWidths.main + minimumWidths.side
        guard width > total else { return width * minimumWidths.main / total }
        return min(max(x, minimumWidths.main), width - minimumWidths.side).rounded()
    }
}

/// An image opened from the list: shown as big as fits, with what it is, the notes that show
/// it (each opens with a click), and what can be done with it.
struct ImageViewer: View {
    @EnvironmentObject private var model: VaultModel
    let image: VaultImage
    @State private var picture: CGImage?
    @State private var pixels: CGSize?
    @State private var showing: [Note]?
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var isConfirmingTrash = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(image.name)
                    .font(.system(size: 28, weight: .bold))
                    .textSelection(.enabled)
                Text(details)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([image.url]) }
                    Button("Open in Preview") { NSWorkspace.shared.open(image.url) }
                    Button("Rename…") {
                        newName = (image.name as NSString).deletingPathExtension
                        isRenaming = true
                    }
                    Button("Move to Trash") { isConfirmingTrash = true }
                }
                .controlSize(.small)
                Group {
                    if let picture {
                        Image(decorative: picture, scale: 2)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: pixels.map { $0.width } ?? .infinity, maxHeight: 640, alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    } else if !image.isDownloaded {
                        Label("In iCloud, not yet on this Mac", systemImage: "icloud.and.arrow.down")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Shown in")
                        .font(.headline)
                    if let showing, showing.isEmpty {
                        Text("No note shows this image.")
                            .foregroundStyle(.secondary)
                    } else if let showing {
                        ForEach(showing) { note in
                            Button(note.title) { model.selection = note.id }
                                .buttonStyle(.link)
                        }
                    }
                }
            }
            .frame(maxWidth: model.store.textColumnWidth, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .task(id: image.url) {
            pixels = EditorImages.shared.size(of: image.url)
            if !image.isDownloaded { try? FileManager.default.startDownloadingUbiquitousItem(at: image.url) }
            picture = await withCheckedContinuation { done in
                EditorImages.shared.picture(of: image.url, pixels: 2400) { done.resume(returning: $0) }
            }
        }
        .task(id: image.path + "\(model.store.indexGeneration)") { showing = await model.store.notesShowing(image) }
        .sheet(isPresented: $isRenaming) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename image").font(.headline)
                TextField("Name", text: $newName)
                    .frame(idealWidth: 320, maxWidth: .infinity)
                    .onSubmit(rename)
                Text(showing.map { $0.isEmpty ? "No note shows it." : "Its embeds in \($0.count == 1 ? "1 note" : "\($0.count) notes") are renamed too." } ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { isRenaming = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Rename", action: rename)
                        .keyboardShortcut(.defaultAction)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
        }
        .confirmationDialog("Move “\(image.name)” to the Trash?", isPresented: $isConfirmingTrash) {
            Button("Move to Trash", role: .destructive) { model.store.trashImage(image) }
        } message: {
            Text(showing.map { $0.isEmpty ? "No note shows it." : "\($0.count == 1 ? "1 note shows" : "\($0.count) notes show") it, and won’t any more." } ?? "")
        }
    }

    private func rename() {
        isRenaming = false
        model.store.renameImage(image, to: newName)
    }

    /// Its size in pixels, on disk, and its folder.
    private var details: String {
        var parts: [String] = []
        if let pixels { parts.append("\(Int(pixels.width)) × \(Int(pixels.height))") }
        if let bytes = try? image.url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        }
        let folder = (image.path as NSString).deletingLastPathComponent
        parts.append(folder.isEmpty ? "Top of the vault" : folder)
        return parts.joined(separator: " · ")
    }
}
