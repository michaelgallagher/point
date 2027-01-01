import ClipKit
import EditorKit
import Foundation
import IndexKit
import MarkdownKit
import Network
import SwiftUI
import VaultKit

/// The vault on the phone: its notes, the bookmarked ones (Obsidian's), which were edited or
/// opened most recently, the one being worked on, and search.
@MainActor
final class PhoneStore: ObservableObject {
    @Published private(set) var notes: [Note] = [] { didSet { tagPages = nil; folderCounts = nil } }
    /// Whether the vault has been read since launch: until then, no notes doesn't mean none.
    @Published private(set) var hasScanned = false
    /// Whether the app has what it needs to show, after launch: the notes, folders and tags. Until
    /// then the launch cover is up, not home half filled in.
    @Published private(set) var isReady = false
    /// Every folder in the vault, by path ("Projects/Point").
    @Published private(set) var folders: [String] = []
    /// Those for templates and attachments, and any holding nothing else: not listed on home
    /// unless they're switched on.
    @Published private(set) var hiddenFolders: Set<String> = []
    /// Each note's tags, from the search index (nested tags as written: `work/point`).
    @Published private(set) var tagsByNote: [Note.ID: [String]] = [:] { didSet { tagPages = nil } }
    /// The tags in each note's properties, which say what it's about; those in its text only
    /// mention (`tagsByNote` has both).
    @Published private(set) var propertyTagsByNote: [Note.ID: [String]] = [:] { didSet { tagPages = nil } }
    /// How the vault's tags are arranged, and what each is about (`.point/tags.json`). Only read
    /// here: it's changed on the Mac.
    @Published private(set) var tagTree = TopicTree() { didSet { tagPages = nil } }
    /// The icons chosen for folders on the Mac (`.point/sidebar.json`). Only read here.
    @Published private(set) var placeIcons = PlaceIcons()
    /// The order the Mac's sidebar has been dragged into, for home's places (`SidebarPlace.key`s).
    @Published private(set) var placeOrder: [String]?
    /// Everyone the notes name, for People: from the index, after each change to it.
    @Published private(set) var vaultPeople = VaultPeople()
    private var vaultPeopleKinds: NoteKinds?
    /// The same people in order, with what's plainly not a person's name apart: put in order
    /// after they're found, so home doesn't wait for it.
    @Published private(set) var peopleIndex = PeopleIndex()
    private var peopleOrdering: Task<Void, Never>?
    /// The property names used in notes, with how many notes use each, most used first.
    @Published private(set) var propertyNames: [(name: String, count: Int)] = []
    @Published private(set) var bookmarks: [ObsidianBookmarks.Bookmark] = []
    /// The places pinned on home, in their order: the phone's own, in its defaults, not the vault's.
    /// Until there are any, `pins` picks some, and `keepPins` keeps those.
    @Published private(set) var chosenPins: [HomePlace]? = PhoneStore.kept("pins") {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(chosenPins), forKey: PhoneVault.defaultsKey("pins")) }
    }
    /// The places switched on or off in All places. The rest are as `isListed` has them.
    @Published private(set) var listedPlaces: [HomePlace: Bool] = UserDefaults.standard.data(forKey: PhoneVault.defaultsKey("listedPlaces"))
        .flatMap { try? JSONDecoder().decode([HomePlace: Bool].self, from: $0) } ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(listedPlaces), forKey: PhoneVault.defaultsKey("listedPlaces")) }
    }
    /// The folders unfolded in All places.
    @Published private(set) var unfoldedFolders = Set(UserDefaults.standard.stringArray(forKey: PhoneVault.defaultsKey("unfoldedFolders")) ?? []) {
        didSet { UserDefaults.standard.set(unfoldedFolders.sorted(), forKey: PhoneVault.defaultsKey("unfoldedFolders")) }
    }
    /// What home had before pins: its tiles, or before those, Favourites and the types with a tile.
    private let earlierPins: [HomePlace] = PhoneStore.kept("homePlaces") ?? ((PhoneStore.kept("favourites") ?? [])
        + (UserDefaults.standard.stringArray(forKey: PhoneVault.defaultsKey("homeKinds")) ?? []).map(HomePlace.kind))
    private static func kept(_ name: String) -> [HomePlace]? {
        UserDefaults.standard.data(forKey: PhoneVault.defaultsKey(name)).flatMap { try? JSONDecoder().decode([HomePlace].self, from: $0) }
    }
    /// The filters saved on the Mac (`.point/sidebar.json`). Only read here.
    @Published private(set) var savedFilters: [SidebarSettings.SavedFilter] = []
    /// How many notes each finds, by its ID, once they're counted.
    @Published private(set) var filterCounts: [String: Int] = [:]
    /// What's typed in the search field, and what's found.
    let search = PhoneSearch()
    /// Goes up each time the search index takes in changed notes, for what's read from it to
    /// be read again.
    @Published private(set) var indexUpdates = 0
    /// Notes show their raw Markdown, every marker visible, as on the Mac: for every note,
    /// until it's turned off or the app quits.
    @Published var showsMarkdown = false
    /// Notes mark spaces, tabs, line breaks and odd invisible characters, as on the Mac (see
    /// `Invisibles`): for every note, kept between launches.
    @Published var showsInvisibles = UserDefaults.standard.bool(forKey: "showsInvisibles") {
        didSet { UserDefaults.standard.set(showsInvisibles, forKey: "showsInvisibles") }
    }
    /// How folders, All notes and tags list their notes, as on the Mac. Recent keeps its own
    /// order, and is the only list that opening a note changes.
    @Published var sort = UserDefaults.standard.string(forKey: "noteSort").flatMap(NoteSort.init) ?? .modified {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: "noteSort") }
    }

    /// How note text is set, from Settings.
    @Published var typography: Typography = UserDefaults.standard.data(forKey: "typography")
        .flatMap { try? JSONDecoder().decode(Typography.self, from: $0) } ?? PhoneTextView.standardTypography {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(typography), forKey: "typography") }
    }

    /// How notes are set for reading, from the Aa menu.
    @Published var reader: ReaderSettings = UserDefaults.standard.data(forKey: "reader")
        .flatMap { try? JSONDecoder().decode(ReaderSettings.self, from: $0) } ?? ReaderSettings() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(reader), forKey: "reader") }
    }
    /// Where the reader was in each note, on this phone.
    let places = ReadingPlaces(file: PhoneVault.storage("Reading/places.json"))

    let root = PhoneVault.root
    /// The vault's settings files as last read, for when they can't be read now (see
    /// `SettingsFileCache`): with no signal, home kept its kinds, bookmarks and clips.
    /// A copy of each note's text, for a note iCloud has taken off the phone to be read with
    /// no signal (see `NoteCopies`). Kept up behind each read of the vault.
    let noteCopies = NoteCopies(folder: PhoneVault.storage("Copies"))
    private var copying: Task<Void, Never>?
    let settingsCache = SettingsFileCache(folder: PhoneVault.storage("Settings"), root: PhoneVault.root,
                                          pretendsNotDownloaded: PhoneVault.pretendsOffline)
    private var index: SearchIndex?
    /// How a clip is going, if one is (see `clip`).
    @Published var clipStatus: ClipStatus?
    /// Notes marked complete, to undo by shaking (see `ShakeToUndo`).
    let marks = UndoManager()
    weak var shakeView: ShakeView?
    /// The note on the screen, which makes changes to itself: made behind it, one that moved its
    /// file left its page empty.
    weak var openSession: NoteSession?

    /// The open note, if it's the one that was marked, here or since opened again.
    private func session(for mark: CompletedMark) -> NoteSession? {
        if let session = mark.session, session.isShowing { return session }
        guard let openSession, openSession.isShowing, openSession.note.id == mark.id else { return nil }
        return openSession
    }

    /// A note whose `source` is this address (a page clipped before).
    func notes(withSource address: String) async -> Note.ID? {
        guard let index, let id = try? await index.notes(matching: NoteQuery([.property("source", .equals(address))])).first,
              note(id) != nil else { return nil }
        return id
    }
    /// The search index, for lists' queries.
    var searchIndex: SearchIndex? { index }
    /// Images and lists that notes embed.
    let embeds = PhoneEmbeds()

    /// Where edits that can't be saved are kept, outside the vault.
    let drafts = NoteDrafts(storage: PhoneVault.storage("Drafts"), vaultKey: PhoneVault.key)
    /// Notes as they were before they changed here, to put back (Earlier versions).
    let versions = NoteVersions(storage: PhoneVault.storage("Versions"), vaultKey: PhoneVault.key)

    init() {
        let start = CACurrentMediaTime()
        defer {
            let ms = Int((CACurrentMediaTime() - start) * 1000)
            if ms > 200 { PhoneVault.log("made the store in \(ms) ms, on the main thread") }
        }
        history = Self.loadHistory(from: historyFile)
        embeds.store = self
        PhoneVault.makeSampleNotes()
        index = try? SearchIndex(url: PhoneVault.storage("Index/vault.sqlite"))
        search.find = { [weak self] query in
            guard let self, let index = self.index else { return nil }
            let results = (try? await index.search(query)) ?? []
            // The notes opened and picked most move up among matches of similar quality.
            return self.history.rank(results, for: query)
        }
        Task { await reload() }
        // Changes from elsewhere (the Mac, through iCloud) and notes arriving: read again.
        presenter = VaultPresenter(root: root, changed: { [weak self] urls in self?.refresh(urls) },
                                   conflicted: { [weak self] url in self?.surfaceConflicts([url]) })
        becameActive = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        network.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            MainActor.assumeIsolated { self?.networkChanged(online: online) }
        }
        network.start(queue: .main)
    }

    func note(_ id: Note.ID) -> Note? { notes.first { $0.id == id } }

    // MARK: Changes from elsewhere

    /// Notes iCloud found changed on two devices before either synced, as a note to show:
    /// the other version is in a conflict copy beside each.
    @Published var conflictNotice: String?
    private var hasLookedForConflicts = false
    private var hasPrunedVersions = false

    /// Writes out iCloud's hidden conflict versions of these notes as conflict copies beside
    /// them (off the main thread), says so, and reads the vault again to show them.
    func surfaceConflicts(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            let copied = await Task.detached(priority: .utility) {
                urls.compactMap { url -> String? in
                    guard ICloudConflicts.has(url) else { return nil }
                    do {
                        return try ICloudConflicts.surface(url).isEmpty ? nil : url.deletingPathExtension().lastPathComponent
                    } catch {
                        PhoneVault.log("couldn't copy out an iCloud conflict of \(url.lastPathComponent): \(error.localizedDescription)")
                        return nil
                    }
                }
            }.value
            guard !copied.isEmpty else { return }
            conflictNotice = copied.count == 1
                ? "“\(copied[0])” was changed on two devices at once. The other version is in a conflict copy beside it."
                : "\(copied.count) notes were changed on two devices at once. The other versions are in conflict copies beside them."
            refresh()
        }
    }

    /// Hears of changes to the vault's folder.
    private var presenter: VaultPresenter?
    private var becameActive: NSObjectProtocol?
    /// Whether the phone has a connection: when one comes back, the vault is read again and
    /// what's still to come from iCloud asked for again, rather than waiting for the app to come
    /// back to the front (or be opened again).
    private let network = NWPathMonitor()
    @Published private(set) var isOnline = true

    private func networkChanged(online: Bool) {
        guard online != isOnline else { return }
        isOnline = online
        PhoneVault.log(online ? "connection back" : "connection lost")
        guard online else { return }
        askedToDownload.removeAll()
        refresh()
    }
    /// How many notes iCloud hasn't brought to the phone yet. Each is asked for, and read
    /// (and indexed) as it arrives.
    @Published private(set) var downloadingCount = 0
    private var askedToDownload: Set<Note.ID> = []
    private var downloadCheck: Task<Void, Never>?

    /// Stops watching the vault (another is being chosen).
    func stopWatching() {
        presenter?.stop()
        presenter = nil
        if let becameActive { NotificationCenter.default.removeObserver(becameActive) }
        becameActive = nil
        network.cancel()
        downloadCheck?.cancel()
    }

    /// Reads the vault again, in the background, once it's been read since launch: only the
    /// files given, if they are (those the presenter heard of), else all of it.
    func refresh(_ urls: Set<URL>? = nil) {
        guard hasScanned, presenter != nil else { return }
        if let urls {
            guard !urls.isEmpty else { return }
            Task { await read(files: urls) }
        } else {
            Task { await reload() }
        }
    }

    /// Fetches the text of notes changed elsewhere as opening one does (a coordinated read,
    /// which iCloud serves at once), rather than waiting for the requested download, which took
    /// up to a minute. Then each is read again. Only notes that were here before: not the
    /// thousands of a first sync.
    private func fetchChanged(_ urls: Set<URL>) {
        guard !urls.isEmpty, urls.count <= 50 else { return }
        Task {
            await Task.detached(priority: .userInitiated) {
                for url in urls { NoteReader.fetch(url) }
            }.value
            refresh(urls)
        }
    }

    /// Copies the notes changed since they were last copied, in the background (the first time,
    /// every note: a few seconds). A newer read of the vault takes over from one under way.
    private func keepCopies(of notes: [Note], all: Bool) {
        copying?.cancel()
        let copies = noteCopies
        copying = Task.detached(priority: .utility) {
            let start = CACurrentMediaTime()
            let copied = copies.update(notes: notes, all: all, isCancelled: { Task.isCancelled })
            if copied > 0 { PhoneVault.log("copied \(copied) notes for reading offline in \(Int((CACurrentMediaTime() - start) * 1000)) ms") }
        }
    }

    /// Asks iCloud for the notes not on the phone yet, and looks again in a few seconds (the
    /// presenter hears of most arrivals; this catches any it doesn't).
    private func requestDownloads(_ scanned: [Note]) {
        let waiting = scanned.filter { !$0.isDownloaded }
        if waiting.count != downloadingCount { downloadingCount = waiting.count }
        // Arrived: asked for again when it's next changed elsewhere (it was asked for only once).
        askedToDownload.formIntersection(waiting.map(\.id))
        let ask = waiting.filter { askedToDownload.insert($0.id).inserted }.map(\.url)
        if !ask.isEmpty {
            Task.detached(priority: .utility) {
                for url in ask { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
            }
        }
        downloadCheck?.cancel()
        guard !waiting.isEmpty else { return }
        let urls = Set(waiting.map(\.url))
        downloadCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.refresh(urls)
        }
    }

    /// The read under way, if one is, and what the next is to look at: all of the vault, or
    /// only these files.
    private var reloading: Task<Void, Never>?
    private var pendingAll = false
    private var pendingFiles: Set<URL> = []

    /// Notes renamed while the app's open, old ID to new, so a screen opened under the old
    /// one (navigation keeps the ID it was given) still finds its note.
    private var renamedIDs: [Note.ID: Note.ID] = [:]

    /// Notes where an ID was, and where it is now: nowhere else from there. (Moved to a folder and back,
    /// one led to the other in a ring, and the note's page was empty.)
    private func rename(_ id: Note.ID, to newID: Note.ID) {
        guard id != newID else { return }
        renamedIDs[id] = newID
        renamedIDs[newID] = nil
    }

    /// A note's ID now, following any renames since `id` was given out.
    func currentID(_ id: Note.ID) -> Note.ID {
        var id = id
        var seen: Set<Note.ID> = []
        while let next = renamedIDs[id], seen.insert(id).inserted { id = next }
        return id
    }

    /// Scans the folder again, and brings the search index up to date behind it. One read at a
    /// time: asked for during one, another follows it, and both callers wait for that.
    func reload() async { await read(all: true) }

    private func read(all: Bool = false, files: Set<URL> = []) async {
        if all { pendingAll = true } else { pendingFiles.formUnion(files) }
        if let reloading { return await reloading.value }
        let task = Task { [weak self] in
            guard let self else { return }
            while pendingAll || !pendingFiles.isEmpty {
                if pendingAll {
                    pendingAll = false
                    pendingFiles = []
                    await scan()
                } else {
                    let files = pendingFiles
                    pendingFiles = []
                    await scan(only: files)
                }
            }
            reloading = nil
        }
        reloading = task
        await task.value
    }

    /// Reads the vault (or only `files`, those heard of as changed: a few milliseconds, where
    /// all of it takes seconds in iCloud Drive), and brings everything up to date behind it.
    private func scan(only files: Set<URL>? = nil) async {
        let root = root
        let start = CACurrentMediaTime()
        // The vault's settings files, read beside the scan, off the main thread: in iCloud Drive
        // a read waits for iCloud, which froze the app and got it stopped at launch.
        let reading = settingsCache.reading
        let settingsRead = Task.detached(priority: .userInitiated) { VaultSettingsRead(root, reading: reading) }
        // On the first read, the tags and properties the index had last time are read beside the
        // scan, so home has its tags when it shows; the index catches up after.
        let early: Task<([Note.ID: [String]]?, [Note.ID: [String]]?, [(name: String, count: Int)]?, [Note.ID: [String: [String]]]?), Never>? = isReady ? nil : index.map { index in
            Task {
                (try? await index.tagsByNote(), await Self.propertyTags(in: index), try? await index.propertyNames(),
                 await Self.peopleValues(in: index, kinds: settingsRead.value.kinds))
            }
        }
        let notesAtStart = notes
        let listed: [Note]
        var result: VaultScanner.Scan?
        if let files {
            guard let changed = await Task.detached(priority: .userInitiated, operation: {
                VaultScanner.rescan(files, in: root, notes: notesAtStart)
            }).value else {
                pendingAll = true // A folder or an image: all of it.
                return
            }
            listed = changed
        } else {
            result = try? await Task.detached(priority: .userInitiated) { try VaultScanner.quickScan(root) }.value
            listed = result?.notes ?? []
        }
        let read = await settingsRead.value
        // A note made, renamed or moved here while the folder was being read: read it again,
        // rather than put back the list from before (a new note's screen went blank as it was
        // named, its new name not in the list).
        if notes != notesAtStart {
            if let files { pendingFiles.formUnion(files) } else { pendingAll = true }
            return
        }
        var scanned = listed
        let before = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let scannedIDs = Set(scanned.map(\.id))
        // Notes not there last time, and those gone: renamed or moved on another device, the
        // one is the other, and what's known about it here follows it (see
        // `NotesMovedElsewhere`, which also lets a rename arrive over two reads).
        var titles: [Note.ID: String] = [:]
        // Notes that were here and changed elsewhere, their text not here yet: fetched now.
        var fetchNow: Set<URL> = []
        for (gone, new) in moves.match(before: notes, after: scanned) {
            noteMovedElsewhere(from: gone.id, to: new)
            // Its title, while its text is on the way: the one it had if it's only moved (or
            // its new name says the same), not if it was renamed for a new title (`…-test`).
            if new.name == gone.name || new.name == NoteNames.fileName(for: gone.title) {
                titles[new.id] = gone.title
            }
            if gone.isDownloaded, !new.isDownloaded { fetchNow.insert(new.url) }
        }
        // How long changes from elsewhere take to reach the phone: each note found changed, and
        // when it was saved (in `spike-timings.txt`, beside Point's own folder).
        if !before.isEmpty {
            for note in scanned {
                guard let known = before[note.id] else { continue }
                let ago = "saved \(Int(Date().timeIntervalSince(note.modified))) s ago"
                if note.modified > known.modified {
                    PhoneVault.log("heard of a change: \(note.title), \(ago)" + (note.isDownloaded ? "" : ", text still coming"))
                } else if note.isDownloaded, !known.isDownloaded {
                    PhoneVault.log("change arrived: \(note.title), \(ago)")
                }
            }
        }
        // A note iCloud hasn't brought yet has only its file name for a title, not
        // its `title:`: the title it had is kept until its text arrives.
        scanned = scanned.map { note in
            guard !note.isDownloaded, let title = titles[note.id] ?? before[note.id]?.title, title != note.title else { return note }
            return Note(id: note.id, url: note.url, title: title, modified: note.modified, created: note.created, isDownloaded: false)
        }
        let appearedNow = before.isEmpty ? [] : scanned.filter { before[$0.id] == nil }
        if let early {
            let (tags, propertyTags, names, people) = await early.value
            if let tags { tagsByNote = tags }
            if let propertyTags { propertyTagsByNote = propertyTags }
            if let names { propertyNames = names }
            if let people { await findPeople(in: people, notes: scanned, kinds: read.kinds, templates: read.settings.templatesFolder) }
        }
        if scanned != notes { notes = scanned }
        hasScanned = true
        for note in scanned where !note.isDownloaded && before[note.id]?.isDownloaded == true { fetchNow.insert(note.url) }
        fetchChanged(fetchNow)
        requestDownloads(scanned)
        NotificationCenter.default.post(name: .phoneVaultScanned, object: self, userInfo: ["appeared": appearedNow])
        // Once a launch, every note checked for conflict versions iCloud kept while one of the
        // devices was offline (those arriving later are heard of by the presenter).
        if !hasLookedForConflicts, !scanned.isEmpty, !PhoneVault.isOwnFolder {
            hasLookedForConflicts = true
            surfaceConflicts(scanned.filter(\.isDownloaded).map(\.url))
        }
        // Notes that are gone take what was learned about them (not while the folder reads
        // as empty, which is more likely unavailable for a moment), once they've had their
        // chance to be found renamed.
        if !scanned.isEmpty {
            let known = history
            history.keepOnly(scannedIDs.union(moves.vanishedBefore.map(\.id)))
            if history != known { historyFile.save(history) }
            places.keepOnly(scannedIDs.union(moves.vanishedBefore.map(\.id)))
            // Once a launch: earlier versions of notes deleted for good (here, on the Mac, or
            // by the trash running out) go too.
            if !hasPrunedVersions {
                hasPrunedVersions = true
                pruneVersions(keeping: scannedIDs.union(moves.vanishedBefore.map(\.id)))
            }
        }
        if let images = result?.images, images != embeds.images { embeds.images = images }
        if let result { folders = result.folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        if read.milliseconds > 500 { PhoneVault.log("read the vault's settings in \(read.milliseconds) ms") }
        // Bookmark changes made with no signal go into the vault's file once it can take them.
        if !pendingBookmarks.isEmpty, pendingBookmarks.flush(vault: root, pretendsNotDownloaded: PhoneVault.pretendsOffline) > 0 {
            PhoneVault.log("wrote bookmark changes kept from earlier")
            showBookmarks(ObsidianBookmarks.load(vault: root, reading: settingsCache.reading))
        } else {
            showBookmarks(read.bookmarks)
        }
        if read.propertyTypes != propertyTypes { propertyTypes = read.propertyTypes }
        if read.settings != settings { settings = read.settings }
        let holding = Set(notes.map { FolderTree.folder(of: $0.id) }).union(embeds.images.map { FolderTree.folder(of: $0.path) })
        let hidden = SpecialFolders.hidden([settings.templatesFolder, settings.attachmentFolder], among: folders, holding: holding)
        if hidden != hiddenFolders { hiddenFolders = hidden }
        // (One that can't be read, or made sense of, leaves the tree as it was.)
        if let tree = read.tagTree, tree != tagTree { tagTree = tree }
        // (One that can't be read, or made sense of, leaves the icons as they were.)
        if let sidebar = read.sidebar {
            self.sidebar = sidebar
            let icons = PlaceIcons(sidebar)
            if icons != placeIcons { placeIcons = icons }
            if sidebar.order != placeOrder { placeOrder = sidebar.order }
            if sidebar.filters != savedFilters { savedFilters = sidebar.filters }
        }
        templates = read.templates
        if read.kinds != kinds { kinds = read.kinds }
        var pointTypes = read.pointTypes
        pointTypes.implied = kinds.choice.map { [kinds.property: $0] } ?? [:]
        if pointTypes != self.pointTypes { self.pointTypes = pointTypes }
        refreshTrash()
        // Notes left untitled when the app last stopped (none is open yet): named, or removed.
        if !isLaunched {
            isLaunched = true
            untitled.forEach { finishUntitled($0) }
        }
        if !isReady {
            isReady = true
            PhoneVault.log("ready \(Int((CACurrentMediaTime() - PhoneVault.launched) * 1000)) ms after launch")
        }
        PhoneVault.log((files.map { "read \($0.count) changed files" } ?? "scanned \(scanned.count) notes")
                       + " in \(Int((CACurrentMediaTime() - start) * 1000)) ms")
        keepCopies(of: scanned, all: files == nil)
        guard let index else { return }
        let indexStart = CACurrentMediaTime()
        let changed = (try? await index.update(notes: scanned)) ?? 0
        if changed > 0 || tagsByNote.isEmpty, let tags = try? await index.tagsByNote() { tagsByNote = tags }
        if changed > 0 || propertyTagsByNote.isEmpty, let tags = await Self.propertyTags(in: index) { propertyTagsByNote = tags }
        if changed > 0 || propertyNames.isEmpty, let names = try? await index.propertyNames() { propertyNames = names }
        if changed > 0 || vaultPeopleKinds != kinds, let values = await Self.peopleValues(in: index, kinds: kinds) {
            await findPeople(in: values, notes: scanned, kinds: kinds, templates: settings.templatesFolder)
        }
        if changed > 0 || noteDetailsKinds != kinds, let values = try? await index.firstValues(of: [kinds.property, "format", "read"]) {
            var details = values.mapValues { NoteDetail(values: $0, typeProperty: kinds.property.lowercased()) }
            // Clips say how long they take to read, in lists.
            if let clips = Clipping.kind(in: kinds), let counts = try? await index.wordCounts(whereProperty: kinds.property, is: clips.name) {
                for (id, words) in counts { details[id, default: NoteDetail()].minutesToRead = Reading.minutes(toReadWords: words) }
            }
            noteDetails = details
            noteDetailsKinds = kinds
        }
        // How notes look by their kind: again after a change, or when the kinds file has.
        if changed > 0 || listLooksKinds != kinds {
            let kinds = kinds, names = kinds.listLookProperties
            let values = names.isEmpty ? [:] : ((try? await index.propertyValues(named: names)) ?? [:])
            let templates = settings.templatesFolder
            let looks = await Task.detached(priority: .utility) {
                NoteKinds.withoutReading(values.compactMapValues { kinds.listLook(values: $0) }, inFolder: templates)
            }.value
            listLooksKinds = kinds
            if looks != listLooks { listLooks = looks }
        }
        if changed > 0 {
            indexUpdates += 1
            PhoneVault.log("indexed \(changed) notes in \(Int((CACurrentMediaTime() - indexStart) * 1000)) ms")
            search.searchAgain()
        }
    }

    // MARK: Links

    /// Where a tapped link leads, for home's navigation to go to.
    @Published var linkedRoute: Route?

    /// Follows a link in a note, as on the Mac: a link to a note that doesn't exist makes it.
    func open(_ link: LinkTarget, from sourceID: Note.ID) {
        let resolver = LinkResolver(notes: notes)
        switch link {
        case .note(let target):
            let id = resolver.resolve(wikiTarget: target, from: sourceID)?.id ?? createLinkedNote(named: target)
            linkedRoute = id.map(Route.note)
        case .file(let destination):
            linkedRoute = resolver.resolve(markdownDestination: destination, from: sourceID).map { .note($0.id) }
        case .web(let url):
            if LinkTarget.opensWithoutAsking(url) { UIApplication.shared.open(url) } else { linkToConfirm = url }
        case .tag(let tag):
            linkedRoute = .tag(tag)
        }
    }

    /// A link that isn't to a web page or email, for home to ask about first: a note from
    /// somewhere else shouldn't start something in another app with one tap.
    @Published var linkToConfirm: URL?
    /// Set when no app on the phone took a link.
    @Published var linkDidNotOpen = false

    func openConfirmed(_ url: URL) {
        UIApplication.shared.open(url) { [weak self] opened in
            if !opened { self?.linkDidNotOpen = true }
        }
    }

    /// What goes between `[[` and `]]` for a link to the note with this title, as on the Mac:
    /// its name, and if that isn't its title, the title as its label.
    func linkText(forTitle title: String) -> String {
        guard let note = notes.first(where: { $0.title == title }) ?? notes.first(where: { $0.title.lowercased() == title.lowercased() }) else { return title }
        return LinkResolver.linkText(for: note)
    }

    /// Note titles for completing a `[[link`, as on the Mac: names starting with the typed text
    /// first, then names with a word starting with it, then names containing it anywhere.
    func titleSuggestions(for partial: String) -> [String] {
        let query = partial.lowercased().trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Array(recent.prefix(20).map(\.title)) }
        func rank(_ title: String) -> Int? {
            let lowered = title.lowercased()
            if lowered.hasPrefix(query) { return 0 }
            if lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) { return 1 }
            if lowered.contains(query) { return 2 }
            return nil
        }
        var ranked: [(title: String, rank: Int)] = []
        for note in notes {
            if let rank = rank(note.title) { ranked.append((note.title, rank)) }
        }
        ranked.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.title.count < $1.title.count }
        var seen = Set<String>()
        var titles: [String] = []
        for entry in ranked where titles.count < 20 && seen.insert(entry.title.lowercased()).inserted {
            titles.append(entry.title)
        }
        return titles
    }

    /// Tags for completing a `#tag`: those starting with the typed text.
    /// Values for a property, as chips under its field, as on the Mac: the values other notes
    /// give it, starting with what's typed, then with a word starting with it (the most used
    /// first, with nothing typed); while a `[[link` is typed, notes to link to. Each once,
    /// whether written as a link or not, less those given already.
    func propertySuggestions(forKey key: String, typed: String, excluding: [String] = [], limit: Int = 6) -> [String] {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("[[") {
            let partial = String(trimmed.dropFirst(2)).replacingOccurrences(of: "]]", with: "")
            let taken = Set(excluding.map { (PropertyLinks.linkedName($0) ?? $0).lowercased() })
            return Array(titleSuggestions(for: partial).filter { !taken.contains($0.lowercased()) }
                .prefix(limit).map { "[[\(linkText(forTitle: $0))]]" })
        }
        let query = trimmed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        // One for people: anyone in the vault.
        if let field = VaultPeople.Field(property: key), !vaultPeople.people.isEmpty {
            let values = propertyValues[key.lowercased()] ?? []
            return peopleSuggestions(for: query, in: field, excluding: excluding, limit: limit)
                .map { VaultPeople.written($0, link: linkText(forPerson: $0), in: field, values: values) }
        }
        func shown(_ value: String) -> String { value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }
        let taken = Set(excluding.map(shown))
        let values = (propertyValues[key.lowercased()] ?? []).filter { !taken.contains(shown($0.value)) && shown($0.value) != query }
        let starting = values.filter { shown($0.value).hasPrefix(query) }
        let wordStarting = query.isEmpty ? [] : values.filter {
            !shown($0.value).hasPrefix(query) && shown($0.value).split(separator: " ").contains { $0.hasPrefix(query) }
        }
        var seen = Set<String>()
        return Array((starting + wordStarting).map(\.value).filter { seen.insert(shown($0)).inserted }.prefix(limit))
    }

    func tagSuggestions(for partial: String) -> [String] {
        let query = partial.lowercased()
        // By another name it goes by too: "sd" finds service-design.
        return Array(allTags.filter { tag in
            tag.lowercased().hasPrefix(query) || (!query.isEmpty && tagTree.aliases(of: tag).contains { $0.lowercased().hasPrefix(query) })
        }.prefix(20))
    }

    /// Where to take a note to as it opens (from its backlink, the link to the note it came
    /// from), until it's taken.
    private var revealing: (id: Note.ID, range: NSRange?, match: SearchPlace?)?

    /// Opens a note linking to another, at the link.
    func open(_ backlink: Backlink) {
        if backlink.range.location != NSNotFound { revealing = (backlink.noteID, backlink.range, nil) }
        linkedRoute = .note(backlink.noteID)
    }

    /// Opens a note at a line of it.
    func open(_ id: Note.ID, at line: NSRange) {
        revealing = (id, line, nil)
        linkedRoute = .note(id)
    }

    /// Opens a note a search found by its text, at what it found.
    func open(_ id: Note.ID, at place: SearchPlace) {
        revealing = (id, nil, place)
        linkedRoute = .note(id)
    }

    /// Where to show in a note being opened, if it was opened at a link or a search's match.
    func revealRange(for id: Note.ID, in text: String) -> NSRange? {
        guard let revealing, revealing.id == id else { return nil }
        self.revealing = nil
        return revealing.range ?? revealing.match?.range(in: text, from: Frontmatter.parse(text).map { NSMaxRange($0.range) } ?? 0)
    }

    private func createLinkedNote(named target: String) -> Note.ID? {
        let name = target.split(separator: "#").first.map(String.init) ?? target
        let title = NoteNames.cleaned((name as NSString).lastPathComponent)
        guard !title.isEmpty, let url = try? NoteFiles.createNamed(title: title, in: root) else { return nil }
        let note = Note(id: url.lastPathComponent, url: url, title: NoteNames.shownTitle(name: url.deletingPathExtension().lastPathComponent, url: url),
                        modified: Date(), created: Date(), isDownloaded: true)
        notes.append(note)
        return note.id
    }

    // MARK: Templates

    /// The vault's Obsidian settings, which say where its templates are.
    private(set) var settings = ObsidianSettings()

    /// List items starting `! `, `? ` and so on are coloured, in the vault's colours.
    var listHighlights: [(character: Character, color: UIColor)] {
        settings.listCallouts.map {
            ($0.character, UIColor(red: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255, blue: CGFloat($0.blue) / 255, alpha: 1))
        }
    }
    /// The templates in the vault's templates folder, by name.
    @Published private(set) var templates: [(name: String, url: URL)] = []

    // MARK: Filters

    /// Somewhere that can be filtered: every note, those not in a folder, or a folder with
    /// those inside it. Or a filter saved on the Mac, by its ID, which is always filtered by it.
    enum FilterPlace: Hashable {
        case all, inbox, folder(String), saved(String)

        /// What its filter's kept under. (No folder's path is "/".)
        var key: String {
            switch self {
            case .all: "/"
            case .inbox: ""
            case .folder(let folder): folder
            case .saved(let id): "/saved:" + id
            }
        }
    }

    func savedFilter(_ id: String) -> SidebarSettings.SavedFilter? { savedFilters.first { $0.id == id } }

    /// What each place's notes are filtered by (`FilterText`'s terms), until it's cleared: kept
    /// on this phone, as it's what's being looked at, not part of the notes.
    @Published private(set) var placeFilters = UserDefaults.standard.dictionary(forKey: PhoneVault.defaultsKey("folderFilters")) as? [String: [String]] ?? [:] {
        didSet { UserDefaults.standard.set(placeFilters, forKey: PhoneVault.defaultsKey("folderFilters")) }
    }

    func filter(in place: FilterPlace) -> [String] {
        if case .saved(let id) = place { return savedFilter(id)?.terms ?? [] }
        return placeFilters[place.key] ?? []
    }

    func setFilter(_ terms: [String], in place: FilterPlace) {
        if case .saved = place { return }
        guard terms != filter(in: place) else { return }
        placeFilters[place.key] = terms.isEmpty ? nil : terms
    }

    /// Whether enough is known of the vault to read a filter. (Before, `type=Meeting` would be
    /// taken for words, and find nothing.)
    var canFilter: Bool { index != nil && (isReady || !propertyNames.isEmpty) }

    /// The notes a filter looks through.
    func notesToFilter(in place: FilterPlace) -> [Note] {
        switch place {
        case .all: notes
        case .inbox: notes.filter { !$0.id.contains("/") }
        case .folder(let folder): notes.inside(folder)
        case .saved(let id): savedFilter(id).map { filter in filter.folder.map { notes.inside($0) } ?? notes } ?? []
        }
    }

    /// Counts what each saved filter finds, for home and All places.
    func countFilters() async {
        guard canFilter, let index else { return }
        var counts: [String: Int] = [:]
        for filter in savedFilters {
            guard let left = await filtering(in: .saved(filter.id), by: FilterTerms(filter.terms)).left(in: index) else { continue }
            guard !Task.isCancelled else { return }
            counts[filter.id] = left.count
        }
        if counts != filterCounts { filterCounts = counts }
    }

    /// Makes a note to be found by a saved filter, as far as a new one can be, as on the Mac.
    func createNote(inFilter id: String) {
        guard let saved = savedFilter(id) else { return }
        var list = FilterText.newNoteList(terms: saved.terms, folder: saved.folder ?? "")
        // (A filter's words are in small letters: the property as the vault writes it.)
        list.conditions = list.conditions.map { condition in
            let name = propertyNames.first { $0.name.lowercased() == condition.subject.lowercased() }?.name ?? condition.subject
            return ListCondition(name, .is, condition.value)
        }
        createNote(for: list)
    }

    func filtering(in place: FilterPlace, by terms: FilterTerms) -> NoteFiltering {
        NoteFiltering(notes: notesToFilter(in: place), terms: terms, looks: listLooks, tagsByNote: propertyTagsByNote,
                      vocabulary: FilterVocabulary(properties: Set(propertyNames.map { $0.name.lowercased() }), tree: tagTree))
    }

    /// The filters saved on the Mac that look in the same place.
    func savedFilters(in place: FilterPlace) -> [SidebarSettings.SavedFilter] {
        switch place {
        case .all: sidebar.filters.filter { $0.folder == nil }
        case .inbox, .saved: []
        case .folder(let folder): sidebar.filters.filter { $0.folder == folder }
        }
    }

    // MARK: Suggestions turned down

    private static let turnedDownKey = PhoneVault.defaultsKey("suggestionsTurnedDown")
    private var turnedDownSuggestions: [Note.ID: [String]] {
        get { UserDefaults.standard.dictionary(forKey: Self.turnedDownKey) as? [Note.ID: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.turnedDownKey) }
    }

    /// The tags and people not to suggest for a note again: kept on this phone.
    func suggestionsTurnedDown(for id: Note.ID) -> Set<String> { Set(turnedDownSuggestions[id] ?? []) }

    func turnDownSuggestion(_ suggestion: String, for id: Note.ID) {
        turnedDownSuggestions[id] = suggestionsTurnedDown(for: id).union([suggestion]).sorted()
    }

    /// The properties to filter a folder's notes by: those chosen for it on the Mac, else Point's
    /// choice, which is kept so they don't change as notes come and go.
    func offeredFilters(in place: FilterPlace, facets: FilterFacets, noteCount: Int, withUnread: Bool) -> [String] {
        let key = PhoneVault.defaultsKey("filterPicks"), limit = FilterFacets.mostOffered(withUnread: withUnread)
        var kept = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] ?? [:]
        let picks = facets.picks(among: noteCount, limit: limit, keeping: kept[place.key] ?? []) ?? kept[place.key] ?? []
        if kept[place.key] != picks {
            kept[place.key] = picks
            UserDefaults.standard.set(kept, forKey: key)
        }
        // (Point's own go with the type first and tags, of which there are most, last.)
        func rank(_ name: String) -> Int { name.lowercased() == kinds.property.lowercased() ? 0 : name.lowercased() == TopicTree.property ? 2 : 1 }
        let ordered = picks.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        // (On the Mac, what's chosen for every note is under "".)
        let chosenIn: String? = switch place { case .all: ""; case .inbox, .saved: nil; case .folder(let folder): folder }
        return sidebar.offeredFilters(in: chosenIn, picks: ordered, limit: limit)
    }

    /// What's set for the vault's folders on the Mac (`.point/sidebar.json`): here, only read.
    private var sidebar = SidebarSettings()

    /// What a plain new note in a folder starts with, as on the Mac: the folder's template,
    /// filled in, or nothing if it has none.
    func startingText(inFolder folder: String) -> String {
        guard let url = sidebar.templateURL(forNewNotesIn: folder, among: templates, templatesFolder: settings.templatesFolder),
              let template = templateText(url) else { return "" }
        return Templates.render(template, title: "", settings: settings)
    }

    // MARK: Property types

    /// The vault's property types, kept where Obsidian keeps them.
    @Published private(set) var propertyTypes = PropertyTypes()

    func setPropertyType(_ type: PropertyType, forKey key: String) {
        guard propertyTypes.type(forKey: key) != type else { return }
        propertyTypes.set(type, forKey: key)
        saveTypes()
    }

    /// The property names to suggest: those in notes, most used first, then those only given a
    /// type so far, and Obsidian's own. A name differing only in case isn't repeated.
    var suggestedPropertyNames: [(name: String, count: Int)] {
        let used = Set(propertyNames.map { $0.name.lowercased() })
        let unused = (propertyTypes.raw.keys + ["aliases", "tags"])
            .filter { !used.contains($0.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var seen: Set<String> = []
        return propertyNames + unused.filter { seen.insert($0.lowercased()).inserted }.map { ($0, 0) }
    }

    /// A property renamed in a note: its type goes with the new name, for that name.
    func renamePropertyType(_ key: String, to newKey: String) {
        let before = propertyTypes
        propertyTypes.rename(key, to: newKey)
        if propertyTypes != before { saveTypes() }
        let pointBefore = pointTypes
        pointTypes.rename(key, to: newKey)
        if pointTypes != pointBefore { try? pointTypes.save(vault: root) }
    }

    private func saveTypes() {
        do {
            try propertyTypes.save(vault: root)
        } catch {
            PhoneVault.log("couldn't save property types: \(error.localizedDescription)")
        }
    }

    // MARK: Kinds of note

    /// What notes can be (`.point/kinds.json`), as on the Mac: offered for new notes from
    /// home's New note, and as `type`'s choices.
    @Published private(set) var kinds = NoteKinds()

    /// How many notes are of each kind, by its name in lowercase (once property values are loaded).
    var kindCounts: [String: Int] {
        Dictionary((propertyValues[kinds.property.lowercased()] ?? []).map { ($0.value.lowercased(), $0.count) }, uniquingKeysWith: +)
    }

    /// A template's text, as last read if it can't be read now: a template iCloud has taken
    /// off the phone waited on iCloud (on the main thread), or with no signal, was empty.
    func templateText(_ url: URL) -> String? {
        settingsCache.data(at: url).map { String(decoding: $0, as: UTF8.self) }
    }

    /// A kind's templates in the templates folder, each with a short label.
    func templates(of kind: NoteKinds.Kind) -> [(label: String, url: URL)] {
        NoteKinds.templates(of: kind, among: templates)
    }

    /// A new note of a kind, from one of its templates (its first, if not given), in the
    /// kind's folder (the vault root, if it has none), with `type` set to the kind.
    func createNote(kind: NoteKinds.Kind, template url: URL? = nil) -> Note.ID? {
        let url = url ?? templates(of: kind).first?.url
        let template = url.flatMap(templateText) ?? ""
        return createNote(in: kind.folder ?? "", text: kinds.text(for: kind, from: Templates.render(template, title: "", settings: settings)))
    }

    // MARK: Point's own kinds, and people

    /// Point's own kinds of property (choice, person, rating, link to note), from the vault's
    /// `.point/types.json`, as on the Mac.
    @Published private(set) var pointTypes = PointTypes()

    /// What to look for beside a note (its earlier meetings with the same people, or the notes on a
    /// post's tags), as on the Mac: people are in the properties of Point's person kind, else
    /// in `people`.
    func recallRules(of frontmatter: Frontmatter?, name: String) -> RecallRules {
        let personKeys = pointTypes.properties.filter { $0.value.type == .person }.map(\.key)
        return RecallRules(frontmatter: frontmatter, name: name, typeProperty: kinds.property,
                           personProperties: personKeys.isEmpty ? ["people"] : personKeys.sorted())
    }

    /// Gives a property one of Point's own kinds (nil: back to Obsidian's types alone). It's
    /// kept in Obsidian's types too, as the type it's written as.
    func setPointType(_ definition: PointTypes.Definition?, forKey key: String) {
        guard pointTypes.definition(forKey: key) != definition else { return }
        pointTypes.set(definition, forKey: key)
        do { try pointTypes.save(vault: root) } catch {
            PhoneVault.log("couldn't save Point's types: \(error.localizedDescription)")
        }
        if let definition, propertyTypes.type(forKey: key) != definition.type.baseType {
            propertyTypes.set(definition.type.baseType, forKey: key)
            saveTypes()
        }
    }

    /// A clip waiting on whether it's in the vault already (`clip`).
    @Published var clipQuestion: ClipQuestion?
    /// Something that went wrong acting on a note from a list (marking it read), until dismissed.
    @Published var listProblem: String?
    /// Each note's type, format and read date, for lists of notes to show under its title.
    @Published private(set) var noteDetails: [Note.ID: NoteDetail] = [:]
    /// The kinds `noteDetails` were worked out with: worked out again when they change (read
    /// with no signal, they could be none, and clips lost their kind until the next launch).
    private var noteDetailsKinds: NoteKinds?

    /// What a list shows under a note's title: its format, minutes to read and where it is for a
    /// clip ("Article · 12 min · Sources"), its type for another typed note ("Meeting"), else its folder. `inFolder`:
    /// the list is a folder's, so the folder isn't said again.
    /// A kind with `detail` in the kinds file says instead what goes first ("Design, Writing ·
    /// Sources").
    func detail(of note: Note, inFolder: Bool = false) -> String? {
        let detail = noteDetails[note.id]
        let folder = FolderTree.folder(of: note.id)
        let folderName = folder.isEmpty || inFolder ? nil : (folder as NSString).lastPathComponent
        let minutes = detail?.minutesToRead.map { "\($0) min" }
        if let shown = listLooks[note.id]?.detail, !shown.isEmpty {
            return [shown.joined(separator: ", "), minutes, folderName].compactMap { $0 }.joined(separator: " · ")
        }
        if isClip(note) {
            return [detail?.format ?? detail?.type, minutes, folderName].compactMap { $0 }.joined(separator: " · ")
        }
        return detail?.type ?? folderName
    }

    /// Whether a note is of the clip kind (Media), which can be read and marked read.
    func isClip(_ note: Note) -> Bool {
        guard let type = noteDetails[note.id]?.type, let kind = Clipping.kind(in: kinds) else { return false }
        return type.caseInsensitiveCompare(kind.name) == .orderedSame
    }

    /// How notes look in lists by their kind (`detail` and `read` in the kinds file), as on
    /// the Mac: only notes that look different are here.
    @Published private(set) var listLooks: [Note.ID: NoteKinds.ListLook] = [:]
    private var listLooksKinds: NoteKinds?

    /// The property that says a note's been read: its kind's `read`, or for a clip, `read`.
    func readProperty(of note: Note) -> String? {
        listLooks[note.id]?.readProperty ?? (isClip(note) ? Clipping.readProperty : nil)
    }

    /// Whether a note can be marked read or unread.
    func canMarkRead(_ note: Note) -> Bool { readProperty(of: note) != nil }

    /// A note that says it's been read.
    func isRead(_ note: Note) -> Bool {
        if let look = listLooks[note.id], look.readProperty != nil { return !look.isUnread }
        return noteDetails[note.id]?.read != nil
    }

    /// Whether a kind's notes say when they were read: it has `read`, or it's the clip kind.
    func tracksReading(kind name: String) -> Bool {
        if let read = kinds.kind(named: name)?.read, !read.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        return Clipping.kind(in: kinds)?.name.caseInsensitiveCompare(name) == .orderedSame
    }

    /// Shows a note as read or not at once, before the index catches up.
    private func showRead(_ id: Note.ID, _ read: Bool) {
        noteDetails[id, default: NoteDetail()].read = read ? Clipping.today() : nil
        if var look = listLooks[id] {
            look.isUnread = !read
            listLooks[id] = look
        }
    }

    /// Where clips wait to be read: the clip kind's folder.
    var clippingsFolder: String { Clipping.kind(in: kinds)?.folder ?? Clipping.defaultFolder }

    /// Whether a clip is waiting in the clippings folder, to be filed once read.
    func isWaiting(_ note: Note) -> Bool { isClip(note) && Clipping.isWaiting(in: FolderTree.folder(of: note.id), clippings: clippingsFolder) }

    /// Mark read (its kind's `read` set to today) and, for a clip in the clippings folder, file
    /// in Sources: from a list.
    func markReadAndFile(_ id: Note.ID) {
        guard let note = note(id), let property = readProperty(of: note) else { return }
        do {
            let disk = try NoteReader.read(note)
            let marked = NoteKinds.markingRead(disk, property: property, on: Clipping.today())
            // Keeping its date edited, so a list in that order doesn't move.
            if marked != disk { _ = try NoteWriter.write(marked, to: note.url, expecting: disk, ifChanged: .saveCopy, keepingDate: true) }
            showRead(id, true)
            // Read: next time, it opens at the top.
            let place = places.place(for: id)
            places.forget(id)
            var mark = CompletedMark(id: id, property: property, before: disk, after: marked)
            mark.place = place.map { place in { [places] in places.keep(place, for: id) } }
            // Kept to undo even if it then can't be filed.
            defer { if marked != disk || mark.filedFrom != nil { keepToUndo(mark) } }
            let filed = isWaiting(note)
            if filed {
                mark.id = try fileInSources(id).note.id
                mark.filedFrom = FolderTree.folder(of: id)
            }
            show(.complete(filed: filed))
            refresh()
        } catch {
            listProblem = "Point couldn’t mark “\(note.title)” complete (\(error.localizedDescription))."
        }
    }

    /// Mark unread: its kind's `read` emptied. From a list.
    func markUnread(_ id: Note.ID) {
        guard let note = note(id), let property = readProperty(of: note) else { return }
        do {
            let disk = try NoteReader.read(note)
            let marked = NoteKinds.markingUnread(disk, property: property)
            if marked != disk { _ = try NoteWriter.write(marked, to: note.url, expecting: disk, ifChanged: .saveCopy, keepingDate: true) }
            showRead(id, false)
            if marked != disk { keepToUndo(incomplete: CompletedMark(id: id, property: property, before: disk, after: marked)) }
            show(.incomplete)
            refresh()
        } catch {
            listProblem = "Point couldn’t mark “\(note.title)” incomplete (\(error.localizedDescription))."
        }
    }

    /// A note just marked, or unmarked, where it's open, so lists show it before the index
    /// catches up.
    func noteMarked(_ id: Note.ID, read: Bool) { showRead(id, read) }

    /// Keeps a note just marked complete, to undo by shaking.
    func keepToUndo(_ mark: CompletedMark) {
        marks.registerUndo(withTarget: self) { $0.undo(mark) }
        marks.setActionName("mark complete")
        shakeView?.listen()
    }

    /// Keeps a note just marked incomplete, to undo by shaking, which gives it back its date.
    func keepToUndo(incomplete mark: CompletedMark) {
        marks.registerUndo(withTarget: self) { $0.undo(incomplete: mark) }
        marks.setActionName("mark incomplete")
        shakeView?.listen()
    }

    private func undo(incomplete mark: CompletedMark) {
        if let session = session(for: mark) {
            guard session.undo(incomplete: mark) else { return }
        } else {
            guard let note = note(mark.id) else {
                listProblem = "Point couldn’t find the note to put it back."
                return
            }
            do {
                let disk = try NoteReader.read(note), text = mark.completed(disk)
                if text != disk { _ = try NoteWriter.write(text, to: note.url, expecting: disk, ifChanged: .saveCopy, keepingDate: true) }
                showRead(note.id, true)
                refresh()
            } catch {
                listProblem = "Point couldn’t put “\(note.title)” back as it was (\(error.localizedDescription))."
                return
            }
        }
        show(.complete(filed: false))
        marks.registerUndo(withTarget: self) { store in
            if let session = store.session(for: mark) { session.markIncomplete() } else { store.markUnread(mark.id) }
        }
        marks.setActionName("mark incomplete")
        shakeView?.listen()
    }

    /// Puts a note marked complete back as it was: byte for byte if it hasn't changed since, or
    /// else with only its read date emptied; and where it was, if it was filed.
    private func undo(_ mark: CompletedMark) {
        var undone = mark
        if let session = session(for: mark) {
            guard let id = session.undo(mark) else { return }
            undone.id = id
        } else {
            guard let note = note(mark.id) else {
                listProblem = "Point couldn’t find the note to put it back."
                return
            }
            do {
                let disk = try NoteReader.read(note)
                let text = mark.undone(disk)
                if text != disk { _ = try NoteWriter.write(text, to: note.url, expecting: disk, ifChanged: .saveCopy, keepingDate: true) }
                showRead(note.id, false)
                if let folder = mark.filedFrom, FolderTree.folder(of: note.id) != folder {
                    let detail = noteDetails[note.id], look = listLooks[note.id]
                    undone.id = try move(note.id, toFolder: folder).note.id
                    noteDetails[undone.id] = detail
                    listLooks[undone.id] = look
                }
                refresh()
            } catch {
                listProblem = "Point couldn’t put “\(note.title)” back as it was (\(error.localizedDescription))."
                return
            }
        }
        mark.place?()
        show(.incomplete)
        marks.registerUndo(withTarget: self) { store in
            if let session = store.session(for: undone) { session.markReadAndFile() } else { store.markReadAndFile(undone.id) }
        }
        marks.setActionName("mark complete")
        shakeView?.listen()
    }

    /// Moves a clip into Sources, making the folder if the vault hasn't one.
    func fileInSources(_ id: Note.ID) throws -> (note: Note, links: Task<Void, Never>) {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(Clipping.readFolder), withIntermediateDirectories: true)
        let moved = try move(id, toFolder: Clipping.readFolder)
        if let detail = noteDetails.removeValue(forKey: id) { noteDetails[moved.note.id] = detail }
        if let look = listLooks.removeValue(forKey: id) { listLooks[moved.note.id] = look }
        return moved
    }

    /// The values each property is given across the vault (by its name, lowercased), most used
    /// first: read from the index when the properties sheet opens, and again after it changes.
    @Published private(set) var propertyValues: [String: [(value: String, count: Int)]] = [:]
    private var propertyValuesUpdate = -1

    func loadPropertyValues() async {
        guard propertyValuesUpdate != indexUpdates, let index else { return }
        let update = indexUpdates
        guard let values = try? await index.propertyValues() else { return }
        propertyValues = values
        if let summaries = try? await index.propertySummaries() { propertySummaries = summaries }
        propertyValuesUpdate = update
    }

    /// What the index says of each property (how many notes, what its values look like), most
    /// used first, for lists' filters: read with the property values.
    @Published private(set) var propertySummaries: [SearchIndex.PropertySummary] = []

    /// What the vault's properties hold, for lists' filters (see `ListVocabulary`, in IndexKit).
    var listVocabulary: ListVocabulary {
        ListVocabulary(pointTypes: pointTypes, propertyTypes: propertyTypes, summaries: propertySummaries,
                       values: { [unowned self] in propertyValueList($0) })
    }

    /// A property's values, each once whatever its case, most used first.
    func propertyValueList(_ key: String) -> [String] {
        var seen = Set<String>()
        return (propertyValues[key.lowercased()] ?? []).map(\.value).filter { seen.insert($0.lowercased()).inserted }
    }

    /// The notes that are lists, for Lists and to mark them in lists of notes.
    @Published private(set) var listNoteIDs: Set<Note.ID> = []
    private var listsUpdate = -1

    func loadLists() async {
        guard listsUpdate != indexUpdates, let index else { return }
        let update = indexUpdates
        guard let ids = try? await index.listNotes() else { return }
        let found = Set(ids)
        if found != listNoteIDs { listNoteIDs = found }
        listsUpdate = update
    }

    /// What goes in a link to someone: their note's name, or theirs if they've none.
    func linkText(forPerson name: String) -> String {
        vaultPeople.person(named: name)?.note.flatMap { note($0) }.map(LinkResolver.linkText(for:)) ?? name
    }

    /// Who to suggest as a name's typed, less those already given (see `VaultPeople.suggestions`).
    func peopleSuggestions(for typed: String, in field: VaultPeople.Field, excluding: [String] = [], limit: Int = 8) -> [String] {
        vaultPeople.suggestions(for: typed, in: field, excluding: excluding, limit: limit).map(\.name)
    }

    /// Notes to link to from a property of the link-to-note kind: those in its folder (any, if
    /// none) whose titles fit what's typed.
    func noteSuggestions(inFolder folder: String?, typed: String, limit: Int = 8) -> [String] {
        let query = typed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        return Array(notes.lazy.filter { note in
            (folder == nil || FolderTree.folder(of: note.id) == folder || note.id.hasPrefix(folder! + "/"))
                && (query.isEmpty || note.title.lowercased().contains(query))
        }.map(\.title).prefix(limit))
    }

    // MARK: New notes

    private var isLaunched = false

    /// New notes not yet named: each takes its name from its first line when it's left, or
    /// goes if it's still empty. Kept across launches, for a note open when the app stopped.
    private var untitled: Set<Note.ID> {
        get { Set(UserDefaults.standard.stringArray(forKey: PhoneVault.defaultsKey("untitled")) ?? []) }
        set {
            UserDefaults.standard.set(Array(newValue), forKey: PhoneVault.defaultsKey("untitled"))
            startingTexts = startingTexts.filter { newValue.contains($0.key) }
            untitledMade = untitledMade.filter { newValue.contains($0.key) }
        }
    }

    /// When each new note not yet named was made here: a note at its path made at another time
    /// is another device's (both once named their first note of the day alike), and is left be.
    private var untitledMade: [Note.ID: Double] {
        get { UserDefaults.standard.dictionary(forKey: PhoneVault.defaultsKey("untitledMade")) as? [Note.ID: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: PhoneVault.defaultsKey("untitledMade")) }
    }

    /// What new notes not yet named started with, if not nothing (a tag): left as it was, a
    /// note goes just as an empty one does.
    private var startingTexts: [Note.ID: String] {
        get { UserDefaults.standard.dictionary(forKey: PhoneVault.defaultsKey("untitledStarts")) as? [Note.ID: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: PhoneVault.defaultsKey("untitledStarts")) }
    }

    func isUntitled(_ id: Note.ID) -> Bool { untitled.contains(id) }

    /// A new note in `folder` ("" for the vault's top level), starting with `text`, to be named
    /// from its first line; or, given a title, named from that at once (a clip).
    /// A note made from a list's "New book", for home to open as it opens a new note.
    @Published var openNewNote: Note.ID?
    /// What a note made from a list needs to be in it, for its screen to say, once.
    private var listNotices: [Note.ID: String] = [:]

    /// Makes a note to be in a list (see `ListNewNote`): in its folder, of its kind, from the
    /// kind's template that fits it best, with the values it asks for; home opens it.
    func createNote(for list: ListDefinition) {
        let new = ListNewNote(list: list, kinds: kinds)
        var rendered = ""
        if let kind = new.kind {
            let texts = templates(of: kind).map { templateText($0.url) ?? "" }
            if let best = new.bestTemplate(among: texts) { rendered = Templates.render(texts[best], title: "", settings: settings) }
        }
        let text = new.text(from: rendered, kinds: kinds)
        guard let id = createNote(in: new.folder, text: text) else { return }
        PhoneVault.log("made \(id) from a list")
        if let needed = ListNewNote.unmet(list, text: text, folder: new.folder).first {
            listNotices[id] = "This note isn’t in the list yet: it needs “\(needed.written)”."
        }
        openNewNote = id
    }

    /// What a note just made from a list needs to be in it, if anything: said once.
    func takeListNotice(for id: Note.ID) -> String? { listNotices.removeValue(forKey: id) }

    func createNote(in folder: String = "", text: String = "", titled title: String? = nil) -> Note.ID? {
        do {
            // Named for its day, `2026-11-06-untitled.md`, until it's left and named from its first line.
            let url = try NoteFiles.createNamed(title: title, text: text, in: url(ofFolder: folder), typeProperty: kinds.property, taken: takenNames)
            let name = url.deletingPathExtension().lastPathComponent
            let note = Note(id: id(of: url, in: folder), url: url, title: NoteNames.shownTitle(name: name, url: url),
                            modified: Date(), created: Date(), isDownloaded: true)
            notes.append(note)
            guard title == nil else { return note.id }
            untitled.insert(note.id)
            untitledMade[note.id] = note.created.timeIntervalSince1970
            if !text.isEmpty { startingTexts[note.id] = text }
            return note.id
        } catch {
            PhoneVault.log("couldn't create a note: \(error.localizedDescription)")
            return nil
        }
    }

    /// Names a new note from its first line, or removes it if it's empty or as it started, once
    /// it's been left (and saved). Only a note read back that way is removed; if it can't be
    /// read, renamed or removed, it stays as it is, to try again next time.
    func finishUntitled(_ id: Note.ID) {
        guard untitled.contains(id) else { return }
        guard let note = note(id) ?? (FileManager.default.fileExists(atPath: root.appendingPathComponent(id).path)
            ? Note(id: id, url: root.appendingPathComponent(id), title: (id as NSString).deletingPathExtension, modified: Date(), created: Date(), isDownloaded: true)
            : nil) else {
            untitled.remove(id) // Gone already.
            return
        }
        // Only a note made here: not another device's under the same name, nor one from before
        // this was known (its file is left as it is, to remove by hand if it's empty).
        guard let made = untitledMade[id], abs(note.created.timeIntervalSince1970 - made) < 120 else {
            untitled.remove(id)
            return
        }
        guard let text = try? NoteReader.read(contentsOf: note.url) else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text == startingTexts[id] {
            guard (try? FileManager.default.removeItem(at: note.url)) != nil else { return }
            untitled.remove(id)
            notes.removeAll { $0.id == id }
            return
        }
        untitled.remove(id)
        // Kept under its untitled name if it can't be named now, to name next time.
        func keep() {
            untitled.insert(id)
            untitledMade[id] = made
        }
        // (A title given in its properties is its title already.)
        guard let title = NoteNames.title(in: text) ?? PlainText.firstLine(of: text), let naming = naming(title, of: note, text: text) else { return }
        let named: Void? = try? rename(note, as: naming) { renamed in
            // (If this fails, its first line still says it all.)
            _ = try? NoteWriter.write(naming.text, to: renamed.url, expecting: text, ifChanged: .report, keepingDate: true)
        }
        if named == nil { keep() }
    }

    /// What giving a note this title makes of its file and its text, as on the Mac (see
    /// `NoteFiles.naming`). Nil for a title with nothing in it.
    func naming(_ title: String, of note: Note, text: String) -> NoteFiles.Naming? {
        NoteFiles.naming(title, text: text, in: note.url.deletingLastPathComponent(), existing: note.url, made: note.created,
                         typeProperty: kinds.property, taken: takenNames, isTemplate: settings.isTemplate(note.id))
    }

    /// Gives a note its new title: its file is renamed if need be, and links to it across the
    /// vault, and its bookmarks, follow, as on the Mac. `writing` then has the note's new text
    /// saved, before anything else reads it. Throws if the file can't be renamed (the note's left
    /// as it was).
    func rename(_ note: Note, as naming: NoteFiles.Naming, writing: (Note) -> Void) throws {
        let vault = notes
        let url = naming.url == note.url ? note.url : try NoteFiles.rename(note.url, to: naming.name)
        untitled.remove(note.id)
        let renamed = moved(note, to: url, title: naming.title)
        writing(renamed)
        let oldTitle = note.title
        Task.detached(priority: .userInitiated) {
            let result = LinkUpdater.updateLinks(to: note, newTitle: renamed.name, notes: vault, retitling: (oldTitle, renamed.title))
            if !result.updatedNotes.isEmpty { PhoneVault.log("updated links in \(result.updatedNotes.count) notes") }
            await self.reload()
        }
    }

    /// Every note's file name, lowercase: a new one mustn't be the same (see `NoteFiles.availableURL`).
    private var takenNames: Set<String> { Set(notes.map { $0.name.lowercased() }) }

    /// Moves a note into a folder ("" for the vault's top level), as on the Mac: its bookmarks
    /// follow, and links to it are updated behind it, by the time `links` is done. Throws if the
    /// file can't be moved (the note's left as it was).
    func move(_ id: Note.ID, toFolder folder: String) throws -> (note: Note, links: Task<Void, Never>) {
        guard let note = note(id) else { throw CocoaError(.fileNoSuchFile) }
        let vault = notes, root = root
        let url = try NoteFiles.move(note.url, toFolder: url(ofFolder: folder))
        let moved = moved(note, to: url, in: folder)
        let newID = moved.id
        let links = Task.detached(priority: .userInitiated) {
            let result = LinkUpdater.updateLinks(afterMoving: note, to: newID, notes: vault, root: root)
            if !result.updatedNotes.isEmpty { PhoneVault.log("updated links in \(result.updatedNotes.count) notes") }
            await self.reload()
        }
        return (moved, links)
    }

    /// Moves a note to the vault's trash, as the Mac does: Deleted Notes, where it can be put
    /// back, here or on the Mac (or in Obsidian). What it was known by (opened, worked on, its
    /// bookmark) goes with it.
    func moveToTrash(_ id: Note.ID) {
        guard let note = note(id) else { return }
        do {
            let name = try VaultTrash.move(note.url, vault: root)
            let record = VaultTrash.Record(deleted: Date(), folder: FolderTree.folder(of: note.id), deletedByPoint: true)
            refreshTrash { $0[name] = record }
        } catch {
            trashProblem = "“\(note.title)” is still in your notes (\(error.localizedDescription))."
            return
        }
        untitled.remove(id)
        notes.removeAll { $0.id == id }
        history.keepOnly(Set(notes.map(\.id)))
        historyFile.save(history)
        if UserDefaults.standard.string(forKey: PhoneVault.defaultsKey("workingOn")) == id { stopWorking() }
        if isBookmarked(id) {
            changeBookmarks(.remove(id))
        }
        Task { await reload() }
    }

    /// Why a note couldn't be deleted, for home to say: its own screen has gone by then.
    @Published var trashProblem: String?

    // MARK: Deleted notes

    /// The notes in the vault's trash, newest first.
    @Published private(set) var deletedNotes: [VaultTrash.Item] = []
    /// Why a deleted note couldn't be put back or deleted for good.
    @Published var deletedNotesProblem: String?
    /// How long the notes Point deletes are kept, as on the Mac by default.
    nonisolated static let keepsDeletedNotesDays = 30

    /// The trash's work, one piece at a time and off the main thread: its records are small files
    /// in the vault, and in iCloud Drive reading one can wait as long as iCloud does (it froze
    /// the app). Each piece waits for the one before, so changes land in order.
    private var trashWork: Task<Void, Never>?

    private func onTrashQueue(_ work: @escaping @MainActor (_ root: URL, _ recordsKey: String) async -> Void) {
        let previous = trashWork, root = root, key = PhoneVault.defaultsKey("trashRecords")
        trashWork = Task {
            await previous?.value
            await work(root, key)
        }
    }

    /// When each note in the trash was deleted, and where from, by its name there: in the
    /// vault for those Point deleted, so the Mac puts them back where they were too.
    nonisolated private static func trashBook(root: URL, key: String) -> TrashRecords {
        TrashRecords(root: root, loadLocal: { UserDefaults.standard.data(forKey: key) },
                     saveLocal: { UserDefaults.standard.set($0, forKey: key) })
    }

    /// Lists the trash, removing for good the notes Point deleted more than 30 days ago, as the
    /// Mac does. Notes found there (put there by Obsidian, say) stay until it's emptied. `change`,
    /// if given, is made to the records first (a note just deleted or put back).
    func refreshTrash(changing change: (@Sendable (inout [String: VaultTrash.Record]) -> Void)? = nil) {
        onTrashQueue { [weak self] root, key in
            let start = CACurrentMediaTime()
            let items = await Task.detached(priority: .userInitiated) {
                Self.tidyTrash(Self.trashBook(root: root, key: key), root: root, changing: change)
            }.value
            let ms = Int((CACurrentMediaTime() - start) * 1000)
            if ms > 500 { PhoneVault.log("read the trash in \(ms) ms") }
            guard let self else { return }
            if items != deletedNotes { deletedNotes = items }
        }
    }

    nonisolated private static func tidyTrash(_ book: TrashRecords, root: URL,
                                              changing change: (@Sendable (inout [String: VaultTrash.Record]) -> Void)?) -> [VaultTrash.Item] {
        func save(_ records: [String: VaultTrash.Record]) {
            do {
                try book.set(records)
            } catch {
                PhoneVault.log("couldn't keep the trash's records: \(error.localizedDescription)")
            }
        }
        if let change {
            var records = book.all
            change(&records)
            save(records)
        }
        book.shareOwn()
        let kept = book.all
        var records = kept
        let now = Date()
        let cutoff = now.addingTimeInterval(-Double(keepsDeletedNotesDays) * 86_400)
        let all = VaultTrash.items(in: root, records: records, now: now)
        var expired: Set<String> = []
        for item in VaultTrash.expired(all, before: cutoff) {
            do {
                try VaultTrash.delete(item)
                expired.insert(item.name)
            } catch {
                PhoneVault.log("couldn't remove \(item.name) from the trash: \(error.localizedDescription)")
            }
        }
        let items = all.filter { !expired.contains($0.name) }
        for item in items where records[item.name] == nil {
            records[item.name] = VaultTrash.Record(deleted: now, folder: item.folder ?? "", deletedByPoint: false)
        }
        // Forget notes no longer there (emptied or put back elsewhere): those deleted on another
        // device in the last week once they've had time to arrive.
        let names = Set(items.map(\.name))
        records = records.filter { names.contains($0.key) || ($0.value.deletedByPoint && $0.value.deleted > now.addingTimeInterval(-7 * 86_400)) }
        if records != kept { save(records) }
        return items
    }

    /// Puts a note back where it was (or at the top level, if its folder is gone).
    func restore(_ item: VaultTrash.Item) {
        do {
            _ = try VaultTrash.restore(item, vault: root)
            let name = item.name
            refreshTrash { $0[name] = nil }
            Task { await reload() }
        } catch {
            deletedNotesProblem = "“\(item.title)” couldn’t be put back (\(error.localizedDescription))."
        }
    }

    func deleteForever(_ item: VaultTrash.Item) {
        do {
            try VaultTrash.delete(item)
        } catch {
            deletedNotesProblem = "“\(item.title)” couldn’t be deleted (\(error.localizedDescription))."
        }
        refreshTrash()
        pruneVersions(keeping: Set(notes.map(\.id)))
    }

    /// Keeps earlier versions only of these notes and those in Deleted Notes (which can be put
    /// back, versions and all), read afresh: the list may not be loaded yet. Off the main thread,
    /// after the trash's work before it.
    private func pruneVersions(keeping noteIDs: Set<Note.ID>) {
        let versions = self.versions
        onTrashQueue { root, key in
            await Task.detached(priority: .utility) {
                let trashed = VaultTrash.items(in: root, records: Self.trashBook(root: root, key: key).all, now: Date()).map { item in
                    guard let folder = item.folder, !folder.isEmpty else { return item.name }
                    return folder + "/" + item.name
                }
                versions.keepOnly(noteIDs.union(trashed))
            }.value
        }
    }

    /// Settings › Clear earlier versions.
    func clearVersions() {
        let versions = self.versions
        Task.detached(priority: .utility) { versions.removeAll() }
    }

    func deleteAllForever() {
        var failed: [String] = []
        for item in deletedNotes {
            do { try VaultTrash.delete(item) } catch { failed.append(item.title) }
        }
        refreshTrash()
        pruneVersions(keeping: Set(notes.map(\.id)))
        if !failed.isEmpty {
            deletedNotesProblem = failed.count == 1 ? "“\(failed[0])” couldn’t be deleted." : "\(failed.count) notes couldn’t be deleted."
        }
    }

    /// Notes gone and appeared between reads, matched as renamed or moved on another device.
    private var moves = NotesMovedElsewhere()

    /// A note renamed or moved on another device: what it was known by follows it, as for a
    /// rename here (the list already has it, from the scan; bookmarks, from the Mac).
    func noteMovedElsewhere(from id: Note.ID, to note: Note) {
        guard id != note.id else { return }
        rename(id, to: note.id)
        if untitled.contains(id) {
            let start = startingTexts[id]
            let made = untitledMade[id]
            untitled.remove(id)
            untitled.insert(note.id)
            startingTexts[note.id] = start
            untitledMade[note.id] = made
        }
        history.renamed(from: id, to: note.id)
        historyFile.save(history)
        places.renamed(from: id, to: note.id)
        versions.move(from: id, to: note.id)
        if UserDefaults.standard.string(forKey: PhoneVault.defaultsKey("workingOn")) == id {
            UserDefaults.standard.set(note.id, forKey: PhoneVault.defaultsKey("workingOn"))
        }
    }

    /// A note's file renamed: the list, and what it was known by (opened, worked on, its
    /// bookmarks), follow it.
    @discardableResult
    private func moved(_ note: Note, to url: URL, in folder: String? = nil, title: String? = nil) -> Note {
        let newID = id(of: url, in: folder ?? (note.id as NSString).deletingLastPathComponent)
        let name = url.deletingPathExtension().lastPathComponent
        let shown = title ?? NoteNames.shownTitle(name: name, url: url)
        let renamed = Note(id: newID, url: url, title: shown,
                           modified: note.modified, created: note.created, isDownloaded: true)
        if let index = notes.firstIndex(where: { $0.id == note.id }) { notes[index] = renamed }
        rename(note.id, to: newID)
        if untitled.contains(note.id) {
            let start = startingTexts[note.id]
            let made = untitledMade[note.id]
            untitled.remove(note.id)
            untitled.insert(newID)
            startingTexts[newID] = start
            untitledMade[newID] = made
        }
        history.renamed(from: note.id, to: newID)
        historyFile.save(history)
        places.renamed(from: note.id, to: newID)
        versions.move(from: note.id, to: newID)
        if UserDefaults.standard.string(forKey: PhoneVault.defaultsKey("workingOn")) == note.id { UserDefaults.standard.set(newID, forKey: PhoneVault.defaultsKey("workingOn")) }
        if isBookmarked(note.id) {
            changeBookmarks(.rename(note.id, to: newID))
        }
        return renamed
    }

    // MARK: Folders and tags

    /// Where a folder is ("" for the vault's top level).
    private func url(ofFolder folder: String) -> URL {
        folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
    }

    /// The ID of the note at `url`, in `folder`.
    private func id(of url: URL, in folder: String) -> Note.ID {
        folder.isEmpty ? url.lastPathComponent : folder + "/" + url.lastPathComponent
    }

    /// Makes a folder called `name` inside `parent` ("" for the vault's top level), as on the
    /// Mac, and returns its path. Throws with a message to show if the name can't be used.
    func createFolder(named name: String, in parent: String) throws -> String {
        // Folder names can't contain the path separators macOS and Obsidian use.
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !clean.isEmpty, !clean.hasPrefix(".") else { throw FolderError("A folder needs a name that doesn’t start with a dot.") }
        let path = parent.isEmpty ? clean : parent + "/" + clean
        let url = root.appendingPathComponent(path, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw FolderError("There’s already a folder or note called “\(clean)” there.") }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        folders = (folders + [path]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return path
    }

    /// Moves a folder, with everything in it, into another ("" for the vault's top level), as on
    /// the Mac, and returns its new path. Throws with a message to show if it can't move.
    func moveFolder(_ path: String, into parent: String) throws -> String {
        try relocate(path, into: parent) { try NoteFiles.moveFolder($0, into: url(ofFolder: parent)) }
    }

    /// Renames a folder where it is, as on the Mac, and returns its new path. Throws with a
    /// message to show if it can't be renamed.
    func renameFolder(_ path: String, to name: String) throws -> String {
        try relocate(path, into: FolderTree.parent(of: path)) { try NoteFiles.renameFolder($0, to: name) }
    }

    /// Moves or renames a folder with `change`, which returns its new URL, in `parent`. What names it by path
    /// follows: links, lists, the vault's settings, and home's tiles.
    private func relocate(_ path: String, into parent: String, _ change: (URL) throws -> URL) throws -> String {
        // Whatever's being written is saved first, where it is now.
        NotificationCenter.default.post(name: .phoneSaveNow, object: nil)
        let prefix = path + "/"
        let vaultBefore = notes, moving = notes.filter { $0.id.hasPrefix(prefix) }
        let url = try change(url(ofFolder: path))
        let newPath = parent.isEmpty ? url.lastPathComponent : parent + "/" + url.lastPathComponent
        guard newPath != path else { return path }
        for note in moving {
            let inside = note.id.dropFirst(prefix.count)
            let folder = ((newPath + "/" + inside) as NSString).deletingLastPathComponent
            moved(note, to: root.appendingPathComponent(newPath + "/" + inside), in: folder, title: note.title)
        }
        folders = folders.map { $0 == path ? newPath : $0.hasPrefix(prefix) ? newPath + $0.dropFirst(path.count) : $0 }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // Its pin on home follows it, and those of anything inside it, and whether it's listed.
        func follow(_ place: HomePlace) -> HomePlace {
            guard case .folder(let folder) = place, folder == path || folder.hasPrefix(prefix) else { return place }
            return .folder(newPath + folder.dropFirst(path.count))
        }
        let places = chosenPins ?? pins, followed = places.map(follow)
        if followed != places { chosenPins = followed }
        let listed = Dictionary(listedPlaces.map { (follow($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        if listed != listedPlaces { listedPlaces = listed }
        unfoldedFolders = Set(unfoldedFolders.map { if case .folder(let folder) = follow(.folder($0)) { folder } else { $0 } })
        let filterMove = FolderMove(from: path, to: newPath)
        let filters = Dictionary(placeFilters.map { folder, terms in
            (filterMove.path(folder) ?? folder, terms.map { FilterText.moving(filterMove, in: $0) })
        }, uniquingKeysWith: { first, _ in first })
        if filters != placeFilters { placeFilters = filters }
        let move = FolderMove(from: path, to: newPath), root = root, trash = PhoneVault.defaultsKey("trashRecords")
        Task.detached(priority: .userInitiated) {
            // (Off the main thread: iCloud may have to fetch any of these.)
            var failed = move.updateSettings(vault: root)
            if !Self.moveSidebar(move, root: root) { failed.append(SidebarSettings.path) }
            do { try Self.trashBook(root: root, key: trash).follow(move) } catch { failed.append("the trash's records") }
            if !failed.isEmpty { PhoneVault.log("couldn't have these follow a moved folder: \(failed.joined(separator: ", "))") }
            let result = move.updateNotes(vaultBefore, root: root) { ListDefinition.moving(move, in: $0) }
            if !result.updatedNotes.isEmpty { PhoneVault.log("updated links in \(result.updatedNotes.count) notes") }
            let missed = result.skippedNotes.count + result.unreadNotes.count
            if missed > 0 { PhoneVault.log("couldn't update links in \(missed) notes") }
            if !failed.isEmpty || missed > 0 {
                let parts = (missed > 0 ? [missed == 1 ? "1 note" : "\(missed) notes"] : []) + failed
                await self.say(folderProblem: "The folder’s in its new place, but these couldn’t be read or changed, so they may still name the old one: \(parts.joined(separator: ", ")).")
            }
            await self.reload()
        }
        return newPath
    }

    /// What didn't follow a folder that moved, to say so.
    @Published var folderProblem: String?
    private func say(folderProblem: String) { self.folderProblem = folderProblem }

    /// The Mac's sidebar settings (icons, saved filters, templates) following a moved folder.
    /// False if they couldn't be read or written.
    nonisolated private static func moveSidebar(_ move: FolderMove, root: URL) -> Bool {
        let url = root.appendingPathComponent(SidebarSettings.path)
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        guard let text = try? NoteReader.read(contentsOf: url), var sidebar = try? SidebarSettings(json: Data(text.utf8)) else { return false }
        guard sidebar.movingFolder(move.old, to: move.new) else { return true }
        guard let json = try? sidebar.json(),
              case .saved? = try? NoteWriter.write(String(decoding: json, as: UTF8.self), to: url, expecting: text, ifChanged: .report) else { return false }
        return true
    }

    struct FolderError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// A folder's icon: the one chosen for it on the Mac, or the usual. "" is the vault root, the
    /// Mac's Inbox.
    func symbol(ofFolder folder: String) -> String {
        folder.isEmpty ? placeIcons.root ?? "tray" : placeIcons.folders[folder] ?? "folder"
    }

    /// The folders directly inside `folder` ("" for the vault's top level), by name.
    func subfolders(of folder: String) -> [String] {
        folders.filter { ($0 as NSString).deletingLastPathComponent == folder }
    }

    /// `folders` in the chosen order: as given (by name), or by the newest note inside each.
    func sorted(folders: [String]) -> [String] {
        guard sort != .title else { return folders }
        var newest: [String: Date] = [:]
        for note in notes {
            var folder = FolderTree.folder(of: note.id)
            while !folder.isEmpty {
                newest[folder] = max(newest[folder] ?? .distantPast, sortDate(note))
                folder = FolderTree.parent(of: folder)
            }
        }
        return folders.sorted { (newest[$0] ?? .distantPast) > (newest[$1] ?? .distantPast) }
    }

    /// Tags at one level of the list, in the order chosen for it.
    func sorted(tags: [String], by order: TagSort) -> [String] {
        let known = knownTagPages()
        return order.sorted(tags, counts: arrangesTags ? known.counts : Dictionary(self.tags.map { ($0.tag.lowercased(), $0.count) }, uniquingKeysWith: +),
                            newest: order == .edited ? tagsNewest() : [:])
    }

    /// When a note with a tag, or one nested in it, was last edited.
    func tagEdited(_ name: String) -> Date? { tagsNewest()[name.lowercased()] }

    private func tagsNewest() -> [String: Date] {
        var known = knownTagPages()
        if let newest = known.newest { return newest }
        let newest: [String: Date]
        if arrangesTags {
            newest = tagTree.newest(ofNotes: notes.lazy.compactMap { note in self.propertyTagsByNote[note.id].map { ($0, note.modified) } })
        } else {
            newest = TopicTree().newest(ofNotes: notes.lazy.compactMap { note in self.tagsByNote[note.id].map { ($0.flatMap(Self.slashed), note.modified) } })
        }
        known.newest = newest
        tagPages = known
        return newest
    }

    /// A tag, and each it's nested in with slashes.
    private static func slashed(_ tag: String) -> [String] {
        let parts = tag.split(separator: "/").map(String.init)
        return (1...max(parts.count, 1)).map { parts.prefix($0).joined(separator: "/") }
    }

    private func sortDate(_ note: Note) -> Date { sort == .created ? note.created : note.modified }

    /// The notes directly in `folder`, in the chosen order.
    func notes(in folder: String) -> [Note] {
        notes.filter { ($0.id as NSString).deletingLastPathComponent == folder }.sorted(by: sort)
    }

    /// How many notes are in a folder, and the folders inside it.
    func noteCount(inFolder folder: String) -> Int {
        if let folderCounts { return folderCounts[folder] ?? 0 }
        var counts: [String: Int] = [:]
        for note in notes {
            var folder = FolderTree.folder(of: note.id)
            while !folder.isEmpty {
                counts[folder, default: 0] += 1
                folder = FolderTree.parent(of: folder)
            }
        }
        folderCounts = counts
        return counts[folder] ?? 0
    }
    /// Worked out once for them all, until the notes change: home lists every folder at the top.
    private var folderCounts: [String: Int]?

    /// Every tag, with how many notes have it (or a tag nested under it), by name.
    var tags: [(tag: String, count: Int)] {
        var known = knownTagPages()
        if let slashed = known.slashed { return slashed }
        var counts: [String: Int] = [:]
        // Each note counts once for a tag, and once for each tag it's nested under.
        for tags in tagsByNote.values { for tag in Set(tags.flatMap(Self.slashed)) { counts[tag, default: 0] += 1 } }
        let slashed = counts.map { (tag: $0.key, count: $0.value) }.sorted { $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
        known.slashed = slashed
        tagPages = known
        return slashed
    }

    /// The notes with a tag (or one nested under it), in the chosen order.
    func notes(taggedWith tag: String) -> [Note] {
        let lowered = tag.lowercased()
        return notes.filter { note in
            (tagsByNote[note.id] ?? []).contains { $0.lowercased() == lowered || $0.lowercased().hasPrefix(lowered + "/") }
        }.sorted(by: sort)
    }

    // MARK: Tags as they're arranged

    private static func propertyTags(in index: SearchIndex) async -> [Note.ID: [String]]? {
        guard let values = try? await index.propertyValues(named: [TopicTree.property]) else { return nil }
        return values.compactMapValues { properties in
            let names = (properties[TopicTree.property] ?? []).map(TopicTree.name(in:)).filter { !$0.isEmpty }
            return names.isEmpty ? nil : names
        }
    }

    /// Whether the vault says how its tags are arranged, not only nesting them with slashes.
    var arrangesTags: Bool { !tagTree.isEmpty }

    /// What's worked out from the tags as pages ask for it, kept until the notes or tags change:
    /// a page draws many times, and there are thousands of notes.
    private struct TagPages {
        /// By name in lower case. Those about each tag, or anything nested in it.
        var counts: [String: Int] = [:]
        /// Every tag as it's spelled, by its name in lower case.
        var spellings: [String: String] = [:]
        /// Those with no place in the tree yet, by name.
        var unplaced: [String] = []
        var titles: [String: [Note.ID]] = [:]
        var of: [String: TagNotes] = [:]
        /// When a note of each was last edited, once it's been asked for.
        var newest: [String: Date]?
        /// Every tag with how many notes have it, as nested with slashes, once it's been asked for.
        var slashed: [(tag: String, count: Int)]?
    }
    private var tagPages: TagPages?

    private func knownTagPages() -> TagPages {
        if let tagPages { return tagPages }
        var known = TagPages()
        known.counts = tagTree.counts(ofNotes: propertyTagsByNote.values)
        for tag in propertyTagsByNote.values.joined() where known.spellings[tag.lowercased()] == nil { known.spellings[tag.lowercased()] = tag }
        for tag in tagsByNote.values.joined() where known.spellings[tag.lowercased()] == nil { known.spellings[tag.lowercased()] = tag }
        known.unplaced = known.spellings.values.filter { !tagTree.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for tag in tagTree.names { known.spellings[tag.lowercased()] = tag }
        known.titles = TagNotes.titles(of: notes)
        tagPages = known
        return known
    }

    /// Every tag, in the tree or in a note, by name.
    var allTags: [String] {
        arrangesTags ? knownTagPages().spellings.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending } : tags.map(\.tag)
    }
    /// How many tags there are, and whether there's one of a name.
    var tagTotal: Int { arrangesTags ? knownTagPages().spellings.count : tags.count }
    func hasTag(_ name: String) -> Bool { arrangesTags ? knownTagPages().spellings[name.lowercased()] != nil : tags.contains { $0.tag.lowercased() == name.lowercased() } }
    var unplacedTags: [String] { knownTagPages().unplaced }
    /// A tag as the tree spells it, or its notes do.
    func tagSpelling(_ name: String) -> String { knownTagPages().spellings[name.lowercased()] ?? name }
    /// How many notes are about a tag, or anything nested in it.
    func tagCount(_ name: String) -> Int { knownTagPages().counts[name.lowercased()] ?? 0 }

    /// What's on a tag's page; its notes in the chosen order where they're shown.
    func tagNotes(_ tag: String) -> TagNotes {
        let key = tag.lowercased()
        var known = knownTagPages()
        if let found = known.of[key] { return found }
        let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let named = TagNotes.named(as: tag, tree: tagTree, among: known.titles, templatesFolder: settings.templatesFolder) {
            noteDetails[$0]?.type?.lowercased() == "project"
        }
        let found = TagNotes(tag: tag, tree: tagTree, named: named.compactMap { byID[$0] }, inProperties: propertyTagsByNote, all: tagsByNote) { byID[$0] }
        known.of[key] = found
        tagPages = known
        return found
    }

    // MARK: Recent

    /// What search learns on this phone: which notes are opened, and which are picked for
    /// what's typed (`SearchHistory`). Kept in the app's own storage, never in the vault.
    private(set) var history = SearchHistory()
    private let historyFile = SearchHistory.File(url: PhoneVault.storage("History/vault.json"))
    /// A note just picked from search, whose screen appearing isn't another open.
    private var pickedID: Note.ID?

    /// What search had learned before: when each note was last opened, kept in the defaults.
    private static func loadHistory(from file: SearchHistory.File) -> SearchHistory {
        // Only Point's own folder had it: a chosen vault starts afresh.
        guard PhoneVault.isOwnFolder, !FileManager.default.fileExists(atPath: file.url.path),
              let data = UserDefaults.standard.data(forKey: "opened"),
              let opened = try? JSONDecoder().decode([Note.ID: Date].self, from: data) else { return file.load() }
        var history = SearchHistory()
        for (id, date) in opened.sorted(by: { $0.value < $1.value }) { history.opened(id, at: date) }
        file.save(history)
        UserDefaults.standard.removeObject(forKey: "opened")
        return history
    }

    func noteOpened(_ id: Note.ID) {
        if pickedID == id {
            pickedID = nil
            return
        }
        history.opened(id)
        historyChanged()
    }

    /// A search result chosen after typing `query`.
    func resultPicked(_ id: Note.ID, for query: String) {
        history.picked(id, for: query)
        pickedID = id
        // Only for the screen that opens now: the note may have been showing already.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.pickedID == id { self?.pickedID = nil }
        }
        historyChanged()
    }

    func forgetSearchHistory() {
        history.forget()
        historyChanged()
    }

    private func historyChanged() {
        historyFile.save(history)
        objectWillChange.send()
    }

    /// Every note, the most recently edited (anywhere) or opened (here) first.
    var recent: [Note] {
        notes.sorted { lastTouched($0) > lastTouched($1) }
    }

    /// The notes last opened on this phone, for switching between them, newest first.
    func recentlyOpened(limit: Int, excluding excluded: Note.ID?) -> [Note] {
        let ids = history.recentlyOpened.filter { $0 != excluded }
        return Array(ids.lazy.compactMap { self.note($0) }.prefix(limit))
    }

    /// What was searched for on this phone, newest first, for Search to offer before typing.
    func recentSearches(limit: Int) -> [String] { history.recentQueries(limit: limit) }

    /// `recent`, under date headings, as a sorted list's are.
    var recentGroups: [(label: String, notes: [Note])] {
        var groups: [(label: String, notes: [Note])] = []
        for note in recent {
            let label = NoteDateGroup.label(for: lastTouched(note))
            if groups.last?.label == label {
                groups[groups.count - 1].notes.append(note)
            } else {
                groups.append((label, [note]))
            }
        }
        return groups
    }

    /// When a note was last edited or opened, whichever is later.
    private func lastTouched(_ note: Note) -> Date { max(note.modified, history.lastOpened(note.id) ?? .distantPast) }

    // MARK: The note being worked on

    /// Notes the note last edited on this phone, and when.
    func noteEdited(_ id: Note.ID) {
        UserDefaults.standard.set(id, forKey: PhoneVault.defaultsKey("workingOn"))
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: PhoneVault.defaultsKey("workingOnDate"))
    }

    /// The note being worked on: the one last edited here, if that was today.
    var workingOn: (note: Note, edited: Date)? {
        let date = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: PhoneVault.defaultsKey("workingOnDate")))
        guard Calendar.current.isDateInToday(date), let id = UserDefaults.standard.string(forKey: PhoneVault.defaultsKey("workingOn")),
              let note = note(id) else { return nil }
        return (note, date)
    }

    /// Where the cursor was in the note being worked on, kept for coming back to it.
    func noteCursor(_ location: Int) { UserDefaults.standard.set(location, forKey: PhoneVault.defaultsKey("workingOnCursor")) }

    /// Going home, or to another note: the app no longer comes back to this one.
    func stopWorking() { UserDefaults.standard.removeObject(forKey: PhoneVault.defaultsKey("workingOn")) }

    /// Coming back into the note being worked on, at launch: its ID, its cursor kept for
    /// `resumeCursor(for:)`.
    func resumeWorking() -> Note.ID? {
        guard let id = workingOn?.note.id else { return nil }
        resuming = (id, UserDefaults.standard.integer(forKey: PhoneVault.defaultsKey("workingOnCursor")))
        return id
    }

    private var resuming: (id: Note.ID, cursor: Int)?

    /// Where to put the cursor in a note being opened, if it's being come back to.
    func resumeCursor(for id: Note.ID) -> Int? {
        guard let resuming, resuming.id == id else { return nil }
        self.resuming = nil
        return resuming.cursor
    }

    // MARK: Bookmarks

    func isBookmarked(_ id: Note.ID) -> Bool { bookmarks.contains { $0.path == id } }

    func toggleBookmark(_ id: Note.ID) {
        UISelectionFeedbackGenerator().selectionChanged()
        changeBookmarks(isBookmarked(id) ? .remove(id) : .add(id))
    }

    func moveBookmarks(from offsets: IndexSet, to destination: Int) {
        var paths = bookmarks.map(\.path)
        paths.move(fromOffsets: offsets, toOffset: destination)
        changeBookmarks(.reorder(paths))
    }

    /// Bookmark changes the vault's file couldn't take yet (with no signal, iCloud couldn't
    /// bring it back to the phone): shown, and written once it can be (see `PendingBookmarks`).
    private var pendingBookmarks = PendingBookmarks(file: PhoneVault.storage("Pending/bookmarks.json"))

    /// Changes the bookmarks in the vault's file, or, if it can't be changed now, keeps the
    /// change to make later. Shown at once either way.
    private func changeBookmarks(_ change: PendingBookmarks.Change) {
        if !pendingBookmarks.make(change, vault: root, pretendsNotDownloaded: PhoneVault.pretendsOffline) {
            PhoneVault.log("bookmarks file can't be changed now: \(pendingBookmarks.changes.count) changes kept for later")
        }
        showBookmarks(ObsidianBookmarks.load(vault: root, reading: settingsCache.reading))
    }

    /// The bookmarks read from the vault, with any changes still waiting to go into it.
    private func showBookmarks(_ read: [ObsidianBookmarks.Bookmark]) {
        let shown = pendingBookmarks.applied(to: read)
        if shown != bookmarks { bookmarks = shown }
    }

    // MARK: People

    private static func peopleValues(in index: SearchIndex, kinds: NoteKinds) async -> [Note.ID: [String: [String]]]? {
        try? await index.propertyValues(named: VaultPeople.properties + [kinds.property.lowercased()])
    }

    private func findPeople(in values: [Note.ID: [String: [String]]], notes: [Note], kinds: NoteKinds, templates: String) async {
        let start = CACurrentMediaTime()
        let found = await Task.detached(priority: .userInitiated) {
            VaultPeople(notes: notes, values: values, typeProperty: kinds.property, personType: kinds.personKind?.name ?? "Person", templatesFolder: templates)
        }.value
        vaultPeopleKinds = kinds
        PhoneVault.log("found \(found.people.count) people in \(Int((CACurrentMediaTime() - start) * 1000)) ms")
        guard found != vaultPeople else { return }
        vaultPeople = found
        peopleOrdering?.cancel()
        let surnames = peopleIndex.surnames
        peopleOrdering = Task {
            let index = await Task.detached(priority: .userInitiated) { PeopleIndex(found, surnames: surnames) }.value
            if !Task.isCancelled { peopleIndex = index }
        }
    }

    /// The folder people's notes are in, whose place shows everyone the notes name, as on the Mac.
    var peopleFolder: String? { vaultPeople.people.isEmpty ? nil : pointTypes.peopleFolder(among: subfolders(of: "")) }

    /// The notes that link to someone, by any of their names, less those with or by them.
    func mentions(of person: VaultPeople.Person) async -> [Note.ID] {
        guard let index else { return [] }
        var seen = Set(person.with + person.by + [person.note].compactMap { $0 }), found: [Note.ID] = []
        for name in person.names {
            found += ((try? await index.notes(matching: NoteQuery([.linksTo(name)]))) ?? []).filter { seen.insert($0).inserted }
        }
        return found
    }

    // MARK: Home's places

    /// The saved filters listed under a folder, or at the top level (nil), as on the Mac.
    private func filters(under folder: String?) -> [HomePlace] {
        let folders = Set(folders)
        return SidebarSettings(filters: savedFilters).filters(under: folder, hasFolder: folders.contains).map { .filter($0.id) }
    }

    /// The folder a place unfolds, if it's one.
    private func folder(of place: HomePlace) -> String? {
        switch place {
        case .folder(let folder): folder.isEmpty ? nil : folder
        case .people: peopleFolder
        default: nil
        }
    }

    /// What's in a folder, as All places unfolds it: its folders, then its saved filters.
    private func places(in place: HomePlace) -> [HomePlace] {
        folder(of: place).map { folder in subfolders(of: folder).map { .folder($0) } + filters(under: folder) } ?? []
    }

    struct PlaceLine: Identifiable {
        let place: HomePlace
        let depth: Int
        /// Whether it's unfolded; nil if there's nothing in it to show.
        let isUnfolded: Bool?
        var id: HomePlace { place }
    }

    /// All places' rows: those listed, and under each that's unfolded, what's in it.
    var placeLines: [PlaceLine] {
        func lines(_ places: [HomePlace], depth: Int) -> [PlaceLine] {
            places.flatMap { place in
                let inside = self.places(in: place), isUnfolded = folder(of: place).map(unfoldedFolders.contains) ?? false
                return [PlaceLine(place: place, depth: depth, isUnfolded: inside.isEmpty ? nil : isUnfolded)]
                    + (isUnfolded ? lines(inside, depth: depth + 1) : [])
            }
        }
        return lines(allPlaces.filter(isListed), depth: 0)
    }

    func toggleUnfolded(_ place: HomePlace) {
        if let folder = folder(of: place) { unfoldedFolders.formSymmetricDifference([folder]) }
    }

    /// Everywhere All places can list, in the order of the Mac's sidebar: Inbox, then the rest as they've
    /// been dragged there, any it doesn't have after the one they'd usually follow.
    var allPlaces: [HomePlace] {
        let peopleFolder = peopleFolder
        var usual: [HomePlace] = [.allNotes] + filters(under: nil)
        if tagTotal > 0 { usual.append(.tags) }
        if peopleFolder == nil, !vaultPeople.people.isEmpty { usual.append(.people) }
        usual += subfolders(of: "").map { $0 == peopleFolder ? .people : .folder($0) }
        var last: [HomePlace] = [.bookmarks]
        if !listNoteIDs.isEmpty { last.append(.lists) }
        if !kinds.isEmpty { last.append(.types) }
        func key(_ place: HomePlace) -> String {
            switch place {
            case .allNotes: SidebarPlace.everything.key
            case .folder(let folder): SidebarPlace.folder(folder).key
            case .tags: SidebarPlace.tags.key
            case .people: SidebarPlace.folder(peopleFolder ?? "People").key
            case .bookmarks: SidebarPlace.bookmarks.key
            case .lists: SidebarPlace.lists.key
            case .types: SidebarPlace.types.key
            case .filter(let id): SidebarPlace.saved(id).key
            case .tag, .kind, .person: "" // (Not listed.)
            }
        }
        // (Those the Mac's sidebar isn't showing go at the end, not after whichever folder's last by name.)
        let known = Set(placeOrder ?? [])
        usual += last.filter { known.contains(key($0)) }
        last.removeAll { known.contains(key($0)) }
        let byKey = Dictionary(usual.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        return [.folder("")] + SidebarSettings(order: placeOrder).arranged(usual.map(key)).compactMap { byKey[$0] } + last
    }

    /// Whether All places lists a place: unless it's been said, all but the folders for templates
    /// and attachments.
    func isListed(_ place: HomePlace) -> Bool {
        if let chosen = listedPlaces[place] { return chosen }
        return switch place {
        case .folder(let folder): !hiddenFolders.contains(folder)
        default: true
        }
    }

    func setListed(_ place: HomePlace, _ isListed: Bool) { listedPlaces[place] = isListed }

    /// The places pinned to home. Until any are: the tiles it had, or if there were none, Inbox,
    /// saved filters, and the fullest folders. One that's missing (a folder gone, a tag no note
    /// has now) isn't shown, but is kept, in case it comes back.
    var pins: [HomePlace] {
        var seen: Set<HomePlace> = []
        func shown(_ places: [HomePlace]) -> [HomePlace] { places.map(standing).filter { exists($0) && seen.insert($0).inserted } }
        if let chosenPins { return shown(chosenPins) }
        let earlier = shown(earlierPins)
        guard earlier.isEmpty else { return earlier }
        let folders = subfolders(of: "").filter { !hiddenFolders.contains($0) }.sorted { noteCount(inFolder: $0) > noteCount(inFolder: $1) }.map(HomePlace.folder)
        return Array(shown([.folder("")] + savedFilters.prefix(3).map { .filter($0.id) } + folders).prefix(Self.pinsPicked))
    }

    private static let pinsPicked = 6

    /// Keeps the places picked for home, so they stay where they are as the folders fill up. Not
    /// until there's a full set: a vault still coming from iCloud might have had only Inbox.
    func keepPins() {
        guard isReady, hasScanned, chosenPins == nil else { return }
        let picked = pins
        if picked.count >= Self.pinsPicked { chosenPins = picked }
    }

    /// The People folder is People.
    private func standing(_ place: HomePlace) -> HomePlace {
        if case .folder(let folder) = place, folder == peopleFolder { return .people }
        return place
    }

    private func exists(_ place: HomePlace) -> Bool {
        switch place {
        case .folder(let folder): folder.isEmpty || folders.contains(folder)
        case .tag(let tag): hasTag(tag)
        case .person(let name): vaultPeople.person(named: name) != nil
        case .kind(let name): kinds.kind(named: name) != nil
        case .people: !vaultPeople.people.isEmpty
        case .tags: tagTotal > 0
        case .types: !kinds.isEmpty
        case .lists: !listNoteIDs.isEmpty
        case .filter(let id): savedFilter(id) != nil
        case .allNotes, .bookmarks: true
        }
    }

    func isPinned(_ place: HomePlace) -> Bool { pins.contains(standing(place)) }

    /// Pins a place to home, after the others, or takes it off.
    func togglePin(_ place: HomePlace) {
        UISelectionFeedbackGenerator().selectionChanged()
        let place = standing(place), shown = pins
        setPins(shown.contains(place) ? shown.filter { $0 != place } : shown + [place], shown: shown)
    }

    /// Home's pins as they've been put in order. Any chosen that `shown` left out, as they're
    /// missing for now, follow.
    func setPins(_ places: [HomePlace], shown: [HomePlace]) {
        let missing = (chosenPins ?? []).filter { !shown.contains(standing($0)) && !places.contains($0) }
        chosenPins = places + missing
    }

    /// What a place is called, and its icon.
    func look(of place: HomePlace) -> (title: String, symbol: String) {
        switch place {
        case .folder(let folder): (folder.isEmpty ? "Inbox" : (folder as NSString).lastPathComponent, symbol(ofFolder: folder))
        case .tag(let tag): (tagSpelling(tag), "tag")
        case .person(let name): (name, "person")
        case .kind(let name): (NoteKinds.plural(name), kinds.kind(named: name)?.shownSymbol ?? "doc.text")
        case .allNotes: ("All notes", placeIcons.allNotes ?? "doc.text")
        case .people: (peopleFolder.map { ($0 as NSString).lastPathComponent } ?? "People", peopleFolder.flatMap { placeIcons.folders[$0] } ?? "person.2")
        case .tags: ("Tags", "tag")
        case .bookmarks: ("Bookmarks", "bookmark")
        case .types: ("Types", "square.grid.2x2")
        case .lists: ("Lists", "list.bullet.rectangle.portrait")
        case .filter(let id): (savedFilter(id)?.name ?? "Filter", "text.page.badge.magnifyingglass")
        }
    }

    /// How many notes, or whatever else, are in one of the places home lists.
    func count(in place: HomePlace) -> Int? {
        switch place {
        case .folder(let folder): folder.isEmpty ? notes.count { !$0.id.contains("/") } : noteCount(inFolder: folder)
        case .allNotes: notes.count
        case .people: vaultPeople.people.count(where: \.isSomeone)
        case .tags: tagTotal
        case .bookmarks: bookmarks.count
        case .types: kinds.kinds.count
        case .lists: listNoteIDs.count
        case .filter(let id): filterCounts[id]
        case .tag, .person, .kind: nil
        }
    }
}

/// Somewhere that can be pinned to home, or that All places lists. (Kept in the defaults by these names: `folder` and
/// `tag` are as they were in Favourites.)
enum HomePlace: Hashable, Codable {
    /// "" is Inbox: the notes in no folder.
    case folder(String)
    case tag(String)
    case person(String)
    case kind(String)
    /// A filter saved on the Mac, by its ID.
    case filter(String)
    case allNotes, people, tags, bookmarks, types, lists

    var route: Route {
        switch self {
        case .folder(let folder): .folder(folder)
        case .tag(let tag): .tag(tag)
        case .person(let name): .person(name)
        case .kind(let name): .kind(name)
        case .allNotes: .notes
        case .people: .people
        case .tags: .tags
        case .bookmarks: .bookmarks
        case .types: .types
        case .lists: .lists
        case .filter(let id): .filter(id)
        }
    }
}

/// Search: what's typed in the search field, and the results, which follow as it changes. An
/// object of its own, not part of the store: as the store's, every keystroke, and Search opening,
/// redrew every page showing the vault, home under Search among them.
@MainActor
final class PhoneSearch: ObservableObject {
    @Published var text = "" {
        didSet { if text != oldValue { searchAgain() } }
    }
    /// Results for `text`, or nil when not searching.
    @Published private(set) var results: [SearchResult]?
    /// Searches the vault (nil if it can't).
    var find: ((String) async -> [SearchResult]?)?
    /// Whether Search is up.
    @Published var isShown = false
    /// The app's window's width, for the bar's search field.
    @Published var windowWidth: CGFloat = 0
    /// Where the bar's search field was when Search opened, in the window, for Search's field
    /// to open out from (nil when Search opened from elsewhere).
    private(set) var from: CGRect?
    /// The note on screen, if one is: Search doesn't offer it among the recent notes.
    var noteShowing: Note.ID?
    private var task: Task<Void, Never>?

    /// Opens Search, from the bar's field at `frame`, or from nowhere in particular.
    func present(from frame: CGRect?) {
        guard !isShown else { return }
        from = frame.flatMap { $0.isEmpty ? nil : $0 }
        isShown = true
    }

    /// Searches for what's typed, if anything, after a pause in typing.
    func searchAgain() {
        task?.cancel()
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            if results != nil { results = nil }
            return
        }
        guard let find else { return }
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000) // Waits for a pause in typing.
            guard !Task.isCancelled, let results = await find(query), !Task.isCancelled else { return }
            self?.results = results
        }
    }
}

/// Links written in properties, as Obsidian writes them (`[[Sam Lee]]`, `[[Sam Lee|Sam]]`).
enum PropertyLinks {
    /// The note a value links to, if it's just one wikilink (`[[Sam Lee]]` gives "Sam Lee").
    static func linkedName(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[["), trimmed.hasSuffix("]]"), trimmed.count > 4 else { return nil }
        let inside = trimmed.dropFirst(2).dropLast(2)
        guard !inside.contains("[["), !inside.contains("]]") else { return nil }
        return inside.split(separator: "|", maxSplits: 1).first.map(String.init)
    }

    /// A name as a link: `Sam Lee` gives `[[Sam Lee]]`; a link stays as it is.
    static func linked(_ value: String) -> String {
        linkedName(value) == nil ? "[[\(value)]]" : value
    }
}


// MARK: Clipping

/// A page that may be in the vault already: the notes it may be, to open one, clip it anyway,
/// or not. Answered once (`answer`), however it's closed.
final class ClipQuestion: Identifiable {
    enum Decision { case open(Note.ID), clip, cancel }
    let title: String
    let matches: [ClipMatching.Match]
    private var resume: ((Decision) -> Void)?

    init(title: String, matches: [ClipMatching.Match], resume: @escaping (Decision) -> Void) {
        self.title = title
        self.matches = matches
        self.resume = resume
    }

    @MainActor func answer(_ decision: Decision) {
        resume?(decision)
        resume = nil
    }
}

/// How a clip is going, shown over home and the note: working, then done (for a moment).
struct ClipStatus: Equatable {
    var text: String
    var symbol: String
    var isWorking = false

    static func complete(filed: Bool) -> Self {
        .init(text: filed ? "Complete, and moved to \(Clipping.readFolder)" : "Marked complete", symbol: "checkmark.circle")
    }
    static let incomplete = Self(text: "Marked incomplete", symbol: "circle")
}

extension PhoneStore {
    /// Clips a page into the vault and opens it, as on the Mac: its article as a note of the
    /// clip kind (in that kind's folder, from its template), or a note with a link if the
    /// article can't be read. A page clipped before opens its note again.
    func clip(_ request: ClipRequest) {
        Task { @MainActor in
            // Opened by the link, Point may still be reading the vault.
            for _ in 0..<150 where !isReady { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard isReady else { return }
            if let existing = await clippedNote(of: request.url) {
                linkedRoute = .note(existing)
                show(ClipStatus(text: "Clipped before", symbol: "doc.on.doc"))
                return
            }
            // Perhaps clipped before at another address, or under a title all but the same.
            let candidates = await clipCandidates()
            var asked = false
            let early = ClipMatching.nearMisses(url: request.url, title: request.title, among: candidates)
            if !early.isEmpty {
                asked = true
                guard await decide(early, title: request.title ?? request.url.host ?? "This page") else { return }
            }
            let shownTitle = request.title ?? request.url.host ?? "the page"
            clipStatus = ClipStatus(text: "Clipping “\(shownTitle)”…", symbol: "scissors", isWorking: true)
            let (clip, couldRead) = await Clipping.read(request)
            // A redirect may lead to a page clipped before.
            if let existing = await clippedNote(of: clip.url) {
                linkedRoute = .note(existing)
                show(ClipStatus(text: "Clipped before", symbol: "doc.on.doc"))
                return
            }
            // Its title, now it's known (the link may not have said), or where it led.
            if !asked {
                let late = ClipMatching.nearMisses(url: clip.url, title: clip.title, among: candidates)
                if !late.isEmpty {
                    clipStatus = nil
                    guard await decide(late, title: clip.title) else { return }
                }
            }
            let kind = Clipping.kind(in: kinds)
            let folder = kind?.folder ?? Clipping.defaultFolder
            let template = kind.flatMap { templates(of: $0).first?.url }.flatMap(templateText)
            let (title, text) = Clipping.note(for: clip, request: request, kind: kind, template: template,
                                              typeProperty: kinds.property, settings: settings)
            try? FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
            guard let id = createNote(in: folder, text: text, titled: title.isEmpty ? nil : title) else {
                show(ClipStatus(text: "Couldn’t make the note", symbol: "exclamationmark.triangle"))
                return
            }
            linkedRoute = .note(id)
            show(couldRead ? ClipStatus(text: "Clipped to \(folder)", symbol: "checkmark.circle")
                 : ClipStatus(text: "Couldn’t read the page, so the note has its link", symbol: "exclamationmark.triangle"))
        }
    }

    /// Every note, with where it was clipped from if it says, to look for near misses in.
    private func clipCandidates() async -> [ClipMatching.Candidate] {
        let sources = (try? await searchIndex?.firstValues(of: ["source"])) ?? [:]
        return notes.map { ClipMatching.Candidate(id: $0.id, title: $0.title, source: sources[$0.id]?["source"]) }
    }

    /// Asks whether a page that may be in the vault already should be clipped: true to clip it
    /// anyway. Opening one of the notes, or cancelling, is false.
    private func decide(_ matches: [ClipMatching.Match], title: String) async -> Bool {
        clipStatus = nil
        let decision = await withCheckedContinuation { continuation in
            clipQuestion = ClipQuestion(title: title, matches: matches) { continuation.resume(returning: $0) }
        }
        switch decision {
        case .clip:
            return true
        case .open(let id):
            linkedRoute = .note(id)
            return false
        case .cancel:
            return false
        }
    }

    /// Clips the link copied last, if there is one: for pages shared by copying their link.
    /// (Reading the clipboard asks permission, the first time.)
    func clipCopiedLink() {
        let pasteboard = UIPasteboard.general
        // Whether there's text or a link asks no permission; reading it brings up iOS's
        // "Allow paste" prompt, so only read when there's something to read.
        guard pasteboard.hasURLs || pasteboard.hasStrings,
              let url = pasteboard.url ?? pasteboard.string.flatMap({ URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            show(ClipStatus(text: "No link copied", symbol: "link"))
            return
        }
        clip(ClipRequest(url: url))
    }

    /// Shows how it went, for a few seconds.
    func show(_ status: ClipStatus) {
        clipStatus = status
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if clipStatus == status { clipStatus = nil }
        }
    }

    /// The note already clipped from this page, if any: its `source` is the address.
    private func clippedNote(of url: URL) async -> Note.ID? {
        for address in Clipping.sources(of: url) {
            if let id = await notes(withSource: address) { return id }
        }
        return nil
    }
}

/// A note's type, format and read date, as its properties give them.
struct NoteDetail: Equatable {
    var type: String?
    var format: String?
    var read: String?
    /// For a clip: minutes to read it.
    var minutesToRead: Int?

    init() {}

    init(values: [String: String], typeProperty: String) {
        type = values[typeProperty]
        format = values["format"]
        read = values["read"]
    }
}

extension PhoneStore {
    /// The formats the vault's clips use, most used first, for Settings.
    func clipFormats() async -> [String] {
        guard let index, let values = try? await index.propertyValues(named: [kinds.property, ReaderFormats.property]) else { return [] }
        return ReaderFormats.used(in: values, kinds: kinds)
    }
}

/// The icons chosen on the Mac for folders, All notes and the vault root, less any this iOS
/// doesn't have: they show as usual.
struct PlaceIcons: Equatable {
    var folders: [String: String] = [:]
    var allNotes: String?
    var root: String?

    init() {}

    init(_ sidebar: SidebarSettings) {
        func known(_ icon: String?) -> String? { icon.flatMap { UIImage(systemName: $0) == nil ? nil : $0 } }
        folders = sidebar.folders.compactMapValues { known($0.icon) }
        allNotes = folders.removeValue(forKey: "")
        root = known(sidebar.inboxIcon)
    }
}

/// The vault's settings files, read together off the main thread (see `PhoneStore.scan`).
private struct VaultSettingsRead: Sendable {
    let bookmarks: [ObsidianBookmarks.Bookmark]
    let propertyTypes: PropertyTypes
    let pointTypes: PointTypes
    let settings: ObsidianSettings
    let templates: [(name: String, url: URL)]
    let kinds: NoteKinds
    /// Nil if the file's there but can't be read, or made sense of.
    let tagTree: TopicTree?
    /// How the Mac's sidebar is set up. Nil if the file's there but can't be read, or made sense of.
    let sidebar: SidebarSettings?
    /// How long reading them took, to log if iCloud kept them waiting.
    let milliseconds: Int

    /// `reading`: through the store's `settingsCache`, so a file iCloud has taken off the
    /// phone reads, with no signal, as it last was rather than as missing.
    init(_ root: URL, reading: SettingsReading) {
        let start = CACurrentMediaTime()
        bookmarks = ObsidianBookmarks.load(vault: root, reading: reading)
        propertyTypes = PropertyTypes.load(vault: root, reading: reading)
        pointTypes = PointTypes.load(vault: root, reading: reading)
        settings = ObsidianSettings.load(vault: root, reading: reading)
        templates = Templates.available(in: root, settings: settings)
        // Each template read now, so it's kept, for a new note made with no signal.
        for template in templates { _ = reading(template.url) }
        kinds = NoteKinds.load(vault: root, reading: reading)
        let tags = root.appendingPathComponent(TopicTree.path)
        if let data = reading(tags) { tagTree = try? TopicTree(json: data) } else {
            tagTree = FileManager.default.fileExists(atPath: tags.path) ? nil : TopicTree()
        }
        let sidebarFile = root.appendingPathComponent(SidebarSettings.path)
        if let data = reading(sidebarFile) { sidebar = try? SidebarSettings(json: data) } else {
            sidebar = FileManager.default.fileExists(atPath: sidebarFile.path) ? nil : SidebarSettings()
        }
        milliseconds = Int((CACurrentMediaTime() - start) * 1000)
    }
}
