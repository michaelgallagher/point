import AppKit
import CryptoKit
import EditorKit
import IndexKit
import MarkdownKit
import OSLog
import UniformTypeIdentifiers
import VaultKit

/// What went wrong, for the unified log. Messages name notes, folders and web addresses,
/// which can be private, so in a release build they're logged as private: hidden in Console
/// and in diagnostic reports, unlike `NSLog`, whose text is public. Readable in debug builds.
enum PointLog {
    private static let logger = Logger(subsystem: "org.mikegallagher.point", category: "vault")

    static func problem(_ message: String) {
        #if DEBUG
        logger.error("\(message, privacy: .public)")
        #else
        logger.error("\(message, privacy: .private)")
        #endif
    }
}

extension Notification.Name {
    /// A note moved or was renamed: `userInfo` has "old" and "new" IDs. Windows follow it.
    static let pointNoteMoved = Notification.Name("PointNoteMoved")
    /// A folder moved: `old` and `new` are its paths.
    static let pointFolderMoved = Notification.Name("PointFolderMoved")
    /// A different vault was opened. Windows start afresh.
    static let pointVaultOpened = Notification.Name("PointVaultOpened")
}

/// The open vault, shared by every window and tab: its notes, search index, tags, file
/// watching and file operations, and the app's display settings.
///
/// Per-window state (the note shown, the folder browsed, search, history) lives in
/// `VaultModel`, one per window.
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var root: URL?
    @Published private(set) var notes: [Note] = [] {
        didSet {
            listVersion += 1
            recentCache = nil
            notesByID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            folderTree = FolderTree(notes: notes, folders: folders)
            // Only when notes come, go or are renamed, not when one is saved.
            let ids = Set(notes.map(\.id))
            if ids != noteIDs {
                noteIDs = ids
                linkResolver = LinkResolver(notes: notes)
                titleIndex = nil
                notesGeneration += 1
            }
        }
    }
    /// Goes up whenever a note, or its tags, changes, so the list can tell when nothing it
    /// shows has (as when only the tab shown has changed).
    private(set) var listVersion = 0
    /// Goes up whenever the index answers a query differently from before (see `noteIDs(matching:)`):
    /// for what's kept from queries' answers, as `listVersion` is for what's kept from the notes.
    private(set) var queryVersion = 0
    /// The notes by ID, to find one without going through them all.
    private(set) var notesByID: [Note.ID: Note] = [:]
    /// Resolves links against the notes as they are now.
    private(set) var linkResolver = LinkResolver(notes: [])
    /// Counts changes to the notes, so editors know to restyle their links.
    private(set) var notesGeneration = 0
    private var noteIDs: Set<Note.ID> = []
    /// The vault's images, wherever they are.
    @Published private(set) var images: [VaultImage] = [] {
        didSet {
            imagesByPath = Dictionary(images.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            let byName = VaultImages.byName(images)
            // Editors restyle when an image comes or goes, as when a note does.
            if Set(byName.keys) != Set(imagesByName.keys) { notesGeneration += 1 }
            imagesByName = byName
            refreshSpecialFolders()
        }
    }
    /// The images by file name, in lowercase, as embeds find them.
    private(set) var imagesByName: [String: VaultImage] = [:]
    private var imagesByPath: [String: VaultImage] = [:]

    /// The image at a path from the vault's root (what a tab showing it holds).
    func image(_ path: String?) -> VaultImage? { path.flatMap { imagesByPath[$0] } }

    /// The images straight inside a folder, by name.
    func images(in place: SidebarPlace) -> [VaultImage] {
        guard case .folder(let folder) = place else { return [] }
        return images.filter { ($0.path as NSString).deletingLastPathComponent == folder }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// Every note's title, lowercased and in words, for completing links as they're typed
    /// without going through every title again at each keystroke. Built when first needed
    /// after notes come, go or are renamed.
    private var titleIndex: [(title: String, lowered: String, words: [Substring])]?
    /// Every folder on disk, including empty ones (which the notes alone wouldn't show).
    private var folders: [String] = [] {
        didSet { folderTree = FolderTree(notes: notes, folders: folders) }
    }
    @Published var errorMessage: String?
    @Published var sort: NoteSort {
        didSet {
            UserDefaults.standard.set(sort.rawValue, forKey: Keys.sort)
            notes = notes.sorted(by: sort)
        }
    }

    /// How the list of people is sorted: those in the most notes first, unless it's changed.
    @Published var peopleSort = PeopleSort(rawValue: UserDefaults.standard.string(forKey: "peopleSort") ?? "") ?? .mentions {
        didSet { UserDefaults.standard.set(peopleSort.rawValue, forKey: "peopleSort") }
    }

    private var watcher: VaultWatcher?
    private(set) var settings = ObsidianSettings() { didSet { refreshSpecialFolders() } }
    /// Notes created untitled, to be named by their first line when left.
    /// Each with the text its folder's template started it with ("" if it started blank): left
    /// just as it started, it's removed.
    private var untitled: [Note.ID: String] = [:]
    #if DEBUG
    func isUntitled(_ id: Note.ID) -> Bool { untitled[id] != nil }
    #endif

    private enum Keys {
        static let bookmark = "vaultBookmark"
        static let sort = "noteSort"
    }

    init() {
        sort = UserDefaults.standard.string(forKey: Keys.sort).flatMap(NoteSort.init) ?? .modified
        restoreVault()
        // Changes can go unreported while the Mac sleeps: the whole vault is looked at again
        // when it wakes. If the vault can't be watched at all, whenever Point comes to the front.
        // (A scan reads only what's changed; the rest costs a file listing.)
        appObservers = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.missedChanges() }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in
                    if self?.watcher?.isWatching == false { self?.missedChanges() }
                    // Kinds are edited by hand, in another app, so they're read again on coming back;
                    // bookmarks change on the iPhone.
                    self?.loadKinds()
                    self?.loadBookmarks()
                    self?.loadSidebar()
                    self?.loadTopics()
                }
            },
        ]
    }

    private var appObservers: [NSObjectProtocol] = []

    // MARK: Opening the vault

    func chooseVault() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open vault"
        panel.message = "Choose the folder that holds your notes. It can be an existing Obsidian vault."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            UserDefaults.standard.set(try VaultLocation.bookmark(for: url), forKey: Keys.bookmark)
        } catch {
            errorMessage = "Point couldn't remember this folder: \(error.localizedDescription)"
        }
        open(url)
    }

    /// Counts the vaults opened, so work started for one is dropped if another opens first.
    private var vaultGeneration = 0
    /// The scan running now, which a reload asked for meanwhile waits for.
    private var scanning: Task<Void, Never>?
    /// Whether something changed during the scan running now, so another is needed after it.
    private var rescanWanted = false

    /// Scans the vault again and shows what's there. One scan at a time: asked for while one
    /// is running (as a burst of changes from iCloud does), one more runs after it, which
    /// this waits for. (Each change started its own scan, and an older one finishing last
    /// showed the vault as it was; one finishing after another vault opened showed its notes
    /// in that vault.)
    func reload() async {
        if let scanning {
            rescanWanted = true
            return await scanning.value
        }
        let generation = vaultGeneration
        let task = Task { [weak self] in
            repeat {
                self?.rescanWanted = false
                await self?.scan(generation: generation)
            } while self?.rescanWanted == true && self?.vaultGeneration == generation
            // In the same step as the last check, so a reload asked for after it starts anew.
            if self?.vaultGeneration == generation { self?.scanning = nil }
        }
        scanning = task
        await task.value
    }

    #if DEBUG
    /// Scans started, and finished with their results shown, for checking coalescing.
    private(set) var debugScans = (started: 0, shown: 0)
    func debugOpen(_ url: URL) { open(url) }
    #endif

    private func scan(generation: Int) async {
        guard let root else { return }
        #if DEBUG
        debugScans.started += 1
        #endif
        let idsAtStart = noteIDs
        do {
            let scanned = try await Task.detached(priority: .userInitiated) {
                try VaultScanner.scanAll(root)
            }.value
            guard generation == vaultGeneration else { return Trace.mark("scan dropped: another vault opened") }
            // A note made, renamed or deleted here while the vault was being read: what was
            // read is out of date (a rename here would look like one elsewhere, undone), so
            // read it again.
            guard noteIDs == idsAtStart else {
                rescanWanted = true
                return Trace.mark("scan dropped: notes changed here meanwhile")
            }
            Trace.mark("rescanned: \(scanned.notes.count) notes")
            #if DEBUG
            debugScans.shown += 1
            #endif
            folders = scanned.folders
            if scanned.images != images { images = scanned.images }
            let listed = scanned.notes.sorted(by: sort)
            let moved = moves.match(before: notes, after: listed)
            hasScanned = true
            notesBeforeScan = [:]
            notes = listed
            for (gone, new) in moved { followMovedElsewhere(gone, to: new) }
            waitForMoves()
            // Once a vault's opened, every note checked for conflict versions iCloud kept
            // while Point wasn't running (those arriving later, the conflict watcher hears of).
            if !hasLookedForConflicts, !notes.isEmpty {
                hasLookedForConflicts = true
                surfaceConflicts(notes.filter(\.isDownloaded).map(\.url))
            }
            lookForSharedFileIDs()
            forgetDeletedNotes()
            propertyTypes = PropertyTypes.load(vault: root) // Obsidian may have changed them.
            loadBookmarks() // The iPhone may have.
            errorMessage = nil
            refreshTags()
            updateIndex()
        } catch {
            guard generation == vaultGeneration else { return }
            errorMessage = "Point couldn't read the vault: \(error.localizedDescription)"
        }
    }

    private func restoreVault() {
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: "PointVault") {
            open(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
            return
        }
        #endif
        guard let bookmark = UserDefaults.standard.data(forKey: Keys.bookmark) else { return }
        do {
            let (url, isStale) = try VaultLocation.resolve(bookmark)
            open(url)
            if isStale, let fresh = try? VaultLocation.bookmark(for: url) {
                UserDefaults.standard.set(fresh, forKey: Keys.bookmark)
            }
        } catch {
            UserDefaults.standard.removeObject(forKey: Keys.bookmark)
            errorMessage = "Point lost access to your vault. Open it again."
        }
    }

    private func open(_ url: URL) {
        vaultGeneration += 1
        scanning = nil
        rescanWanted = false
        watcher?.stop()
        conflictWatcher?.stop()
        hasLookedForConflicts = false
        warnedOfSharedIDs = []
        root?.stopAccessingSecurityScopedResource()
        _ = url.startAccessingSecurityScopedResource()
        root = url
        hasScanned = false
        notesBeforeScan = [:]
        folders = []
        notes = []
        moves = NotesMovedElsewhere()
        settings = ObsidianSettings.load(vault: url)
        propertyTypes = PropertyTypes.load(vault: url)
        pointTypes = PointTypes.load(vault: url)
        loadFolding(for: url)
        loadKinds()
        topicTree = TopicTree()
        topicsByNote = [:]
        topicsBeforeRename = nil
        loadSidebar()
        loadTopics()
        indexedTags = [:]
        listLooks = [:]
        daysByNote = [:]
        listLooksLoaded = false
        propertyValues = [:]
        propertySummaries = []
        queryResults = [:]
        valueListCache = [:]
        tagTree = TagTree(tagsByNote: [])
        pins = (UserDefaults.standard.stringArray(forKey: "pins." + Self.vaultKey(url)) ?? []).compactMap(SidebarPlace.init(key:))
        moveBookmarksIntoVault(url)
        loadBookmarks()
        openIndex(for: url)
        openSearchHistory(for: url)
        watcher = VaultWatcher(root: url, onChange: { [weak self] urls in
            Task { @MainActor in self?.filesChanged(urls) }
        }, onMissedChanges: { [weak self] in
            Task { @MainActor in self?.missedChanges() }
        })
        conflictWatcher = ConflictWatcher(root: url) { [weak self] note in self?.surfaceConflicts([note]) }
        if watcher?.isWatching != true {
            Self.showProblem("Point can’t watch this vault for changes",
                             detail: "Changes made in Obsidian or on other devices will show when Point next comes to the front.")
        }
        NotificationCenter.default.post(name: .pointVaultOpened, object: self)
        refreshTrash()
        Task { await reload() }
        copyDaily(url)
    }

    // MARK: Daily copies

    /// The copies of the whole vault kept outside it, one a day (see `VaultCopies`).
    var dailyCopies: VaultCopies? { root.map(Self.dailyCopies(of:)) }
    /// When the latest was made, for Settings.
    @Published private(set) var lastDailyCopy: Date?
    private var dailyCopying: Task<Void, Never>?

    private static func dailyCopies(of root: URL) -> VaultCopies {
        let storage = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Point/Daily copies", isDirectory: true)
        return VaultCopies(storage: storage, vaultKey: vaultKey(root))
    }

    /// Copies the vault now, if it hasn't been today, and looks again every hour while it's open.
    private func copyDaily(_ url: URL) {
        dailyCopying?.cancel()
        let copies = Self.dailyCopies(of: url)
        lastDailyCopy = copies.all().first?.made
        #if DEBUG
        // (Test vaults don't need them. `-PointDailyCopies YES` to try them.)
        guard UserDefaults.standard.bool(forKey: "PointDailyCopies") else { return }
        #endif
        dailyCopying = Task { [weak self] in
            var hasSaid = false
            while !Task.isCancelled {
                // (Not while the app's still opening.)
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                let started = Date()
                let result = await Task.detached(priority: .utility) { Result { try copies.makeDaily(of: url) } }.value
                guard !Task.isCancelled, let self else { return }
                switch result {
                case .success(let made?):
                    self.lastDailyCopy = made.copy.made
                    Trace.mark("copied the vault, \(made.notes) notes, in \(Int(Date().timeIntervalSince(started) * 1000)) ms; \(made.missing.count) missing")
                    if !made.missing.isEmpty { PointLog.problem("\(made.missing.count) files in iCloud couldn't be fetched for the daily copy") }
                    if made.hasShrunk {
                        Self.showProblem("Your vault has far fewer notes than it did",
                                         detail: "Point copied it as it is, and is keeping every older daily copy. They’re in Settings, under Sidebar.")
                    }
                case .success(nil): break
                case .failure(let error):
                    PointLog.problem("couldn't copy the vault: \(error.localizedDescription)")
                    // Tried again in an hour; said once it's gone on for days.
                    if !hasSaid, let last = self.lastDailyCopy, Date().timeIntervalSince(last) > 3 * 86_400 {
                        hasSaid = true
                        Self.showProblem("Point hasn’t been able to copy your vault for three days", error)
                    }
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    // MARK: Notes renamed or moved elsewhere

    /// Notes gone and appeared between scans, matched as renamed or moved outside Point.
    private var moves = NotesMovedElsewhere()
    /// Notes gone in the last scan and not yet found renamed, by ID: windows keep showing
    /// them meanwhile (see `VaultModel.note`), as a rename can arrive over two scans.
    private(set) var notesGoingElsewhere: [Note.ID: Note] = [:]

    /// Whether the vault's been scanned since it was opened.
    private var hasScanned = false
    /// Notes asked for by ID before the first scan, made from their files (nil: no such file).
    private var notesBeforeScan: [Note.ID: Note?] = [:]

    /// Until the vault's first scan, a note by its ID, made from its file if there's one: the
    /// tabs the window was left with open at once, rather than as start pages until the scan
    /// is done. Once it is, the scan's notes (with the same IDs) take over. Nil after that.
    func noteBeforeScan(_ id: Note.ID) -> Note? {
        guard !hasScanned, let root, id.hasSuffix(".md") else { return nil }
        if let known = notesBeforeScan[id] { return known }
        let url = root.appendingPathComponent(id)
        var note: Note?
        if Self.isInside(url, root, allowingRoot: false),
           let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .creationDateKey]),
           values.isRegularFile == true {
            note = Note(id: id, url: url, title: NoteNames.shownTitle(name: url.deletingPathExtension().lastPathComponent, url: url),
                        modified: values.contentModificationDate ?? Date(), created: values.creationDate ?? Date(), isDownloaded: true)
        }
        notesBeforeScan[id] = note
        Trace.mark("note before scan: \(id) \(note == nil ? "missing" : "made")")
        return note
    }
    private var moveCheck: Task<Void, Never>?

    /// A note renamed or moved on the iPhone, in Obsidian or in Finder: its editors, what
    /// Point knows about it, and windows showing it follow it, as for a rename here. (Its
    /// bookmark is moved by whatever renamed it, and read again with the scan.)
    private func followMovedElsewhere(_ gone: Note, to new: Note) {
        Trace.mark("followed a note moved elsewhere: \(gone.id) → \(new.id)")
        EditorSession.follow(gone.url, to: new)
        if let start = untitled.removeValue(forKey: gone.id) { untitled[new.id] = start }
        searchHistory.renamed(from: gone.id, to: new.id)
        foldMemory?.renamed(from: gone.id, to: new.id)
        undoHistories.renamed(from: gone.id, to: new.id)
        versions?.move(from: gone.id, to: new.id)
        if pendingOpen?.id == gone.id { pendingOpen?.id = new.id }
        saveSearchHistory()
        NotificationCenter.default.post(name: .pointNoteMoved, object: self, userInfo: ["old": gone.id, "new": new.id])
    }

    /// Notes gone and not yet matched are kept showing for one more scan, which runs shortly
    /// if nothing else starts one: then they're gone (deleted), or followed.
    private func waitForMoves() {
        let waiting = Dictionary(moves.vanishedBefore.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if waiting != notesGoingElsewhere { notesGoingElsewhere = waiting }
        moveCheck?.cancel()
        guard !waiting.isEmpty else { return }
        moveCheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.reload()
        }
    }

    // MARK: Notes iCloud takes for one another

    /// The notes last warned of, not to say it again at each read of the vault.
    private var warnedOfSharedIDs: [[Note.ID]] = []
    private var lookingForSharedIDs: Task<Void, Never>?

    /// Looks for notes with the same file ID (see `FileIDs`), after each full read of the vault:
    /// iCloud syncs only one of them, and says nothing. Point doesn't make them, but another app
    /// can. Said as an alert, naming them, as it means notes that are only on this Mac.
    private func lookForSharedFileIDs() {
        lookingForSharedIDs?.cancel()
        guard let root else { return }
        let notes = notes, generation = vaultGeneration
        lookingForSharedIDs = Task { [weak self] in
            let shared = await Task.detached(priority: .utility) { FileIDs.shared(among: notes, trashOf: root) }.value
            guard let self, !Task.isCancelled, generation == vaultGeneration else { return }
            let ids = shared.map { $0.map(\.id) }
            guard ids != warnedOfSharedIDs else { return }
            warnedOfSharedIDs = ids
            guard !ids.isEmpty else { return }
            let most = 8
            Self.showProblem("Some notes aren’t syncing",
                             detail: "iCloud takes these notes for the same file, so only one of each reaches your other devices. They’re all safe on this Mac. Don’t move, rename or delete them, or empty the trash, until it’s put right.\n\n"
                                + ids.prefix(most).map { "• " + $0.map { String($0.dropLast(3)) }.joined(separator: "\n   and ") }.joined(separator: "\n")
                                + (ids.count > most ? "\n\nAnd \(ids.count - most) more." : ""))
        }
    }

    // MARK: iCloud's conflict versions

    private var conflictWatcher: ConflictWatcher?
    private var hasLookedForConflicts = false

    /// Writes out iCloud's hidden conflict versions of these notes as conflict copies beside
    /// them (off the main thread), and says so, as the iPhone does. A note open in an editor
    /// is left to it: it asks which version to keep.
    private func surfaceConflicts(_ urls: [URL]) {
        let open = EditorSession.openPaths()
        let notes = urls.filter { $0.pathExtension.lowercased() == "md" && !open.contains($0.resolvingSymlinksInPath().path) }
        guard !notes.isEmpty else { return }
        let generation = vaultGeneration
        Task {
            let copied = await Task.detached(priority: .utility) {
                notes.compactMap { url -> String? in
                    guard ICloudConflicts.has(url) else { return nil }
                    do {
                        return try ICloudConflicts.surface(url).isEmpty ? nil : url.deletingPathExtension().lastPathComponent
                    } catch {
                        PointLog.problem("couldn't copy out an iCloud conflict of \(url.lastPathComponent): \(error.localizedDescription)")
                        return nil
                    }
                }
            }.value
            guard !copied.isEmpty, generation == vaultGeneration else { return }
            Trace.mark("wrote out iCloud conflicts: \(copied.joined(separator: ", "))")
            vaultChangeNotice = VaultChangeNotice(
                text: copied.count == 1
                    ? "“\(copied[0])” was changed on two devices at once: the other version is in a conflict copy"
                    : "\(copied.count) notes were changed on two devices at once: the other versions are in conflict copies",
                canUndo: false, symbol: "exclamationmark.triangle", isWarning: true)
            await reload()
        }
    }

    /// Something in the vault changed, here or elsewhere: rescan, and tell open notes.
    private func filesChanged(_ urls: [URL]) {
        NotificationCenter.default.post(name: .pointFilesChanged, object: self, userInfo: ["urls": urls])
        surfaceConflicts(urls)
        Task { await reload() }
    }

    /// Changes may have gone unreported: rescan, and have every open note check its file.
    private func missedChanges() {
        guard root != nil else { return }
        Trace.mark("rescanning everything")
        NotificationCenter.default.post(name: .pointFilesChanged, object: self, userInfo: ["urls": [URL](), "all": true])
        Task { await reload() }
    }

    // MARK: Creating, renaming and deleting

    /// Creates a folder called `name` inside `parent` ("" is the vault root) and returns its
    /// path, or nil (with a message) if it can't.
    func createFolder(named name: String, in parent: String) -> String? {
        guard let root else { return nil }
        // Folder names can't contain the path separators macOS and Obsidian use.
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !clean.isEmpty, !clean.hasPrefix(".") else {
            errorMessage = "A folder needs a name that doesn't start with a dot."
            return nil
        }
        let path = parent.isEmpty ? clean : parent + "/" + clean
        let url = root.appendingPathComponent(path, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "There's already a folder or file called \"\(clean)\" there."
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            folders.append(path)
            return path
        } catch {
            errorMessage = "Point couldn't make the folder: \(error.localizedDescription)"
            return nil
        }
    }

    /// Creates a note in `folder` ("" is the vault root) and returns its ID: untitled (to be
    /// named by its first line), unless given a title. Point names it from its title
    /// (`a-title.md`, the title in its `title:`; see `NoteNames`), unless `dated` is false
    /// (templates, named as their title). `fromFolderTemplate`: its text is only what its folder
    /// starts notes with, so left like that it's as good as empty.
    func createNote(text: String = "", titled title: String? = nil, inFolder folder: String, dated: Bool = true, fromFolderTemplate: Bool = false) -> Note.ID? {
        guard let root else { return nil }
        do {
            let directory = folder.isEmpty ? root : root.appendingPathComponent(folder)
            let url = dated ? try NoteFiles.createNamed(title: title, text: text, in: directory, typeProperty: kinds.property, taken: takenNames)
                : try NoteFiles.create(title: title ?? NoteFiles.untitledName(), text: text, in: directory)
            let id = folder.isEmpty ? url.lastPathComponent : folder + "/" + url.lastPathComponent
            let name = url.deletingPathExtension().lastPathComponent
            add(Note(id: id, url: url, title: dated ? (title ?? NoteNames.fallbackTitle(for: name)) : name,
                     modified: Date(), created: Date(), isDownloaded: true))
            if title == nil { untitled[id] = fromFolderTemplate ? text : "" }
            return id
        } catch {
            errorMessage = "Couldn't create a note: \(error.localizedDescription)"
            return nil
        }
    }

    private func add(_ note: Note) {
        notes = (notes + [note]).sorted(by: sort)
    }

    /// Names a note created untitled after its first line, or removes it if it stayed empty
    /// (or just as its folder's template started it).
    func finishUntitledNote(_ id: Note.ID, removingIfEmpty: Bool = true) {
        guard let start = untitled[id], let note = notes.first(where: { $0.id == id }) else { return }
        // Its edits saved first, and read back: only a note known to be empty is removed. If
        // either fails, it stays as it is, untitled (the editor says why it couldn't save).
        guard EditorSession.save(note.url) else { return }
        let text: String
        do {
            text = try NoteReader.read(contentsOf: note.url)
        } catch {
            PointLog.problem("couldn't read \(note.id) to name it: \(error.localizedDescription)")
            return
        }
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text == start
        // Empty but kept (still open in a tab): stays untitled, to be named when it has text.
        if isEmpty, !removingIfEmpty { return }
        if isEmpty {
            do {
                try FileManager.default.removeItem(at: note.url) // Empty, and created by us moments ago.
            } catch {
                Self.showProblem("Couldn’t remove the empty note “\(note.title)”", error)
                return
            }
            untitled[id] = nil
            EditorSession.release(note.url)
            notes.removeAll { $0.id == id }
            return
        }
        untitled[id] = nil
        guard let line = PlainText.firstLine(of: text) else { return }
        // Named by Point: its first line is its title, and its name follows.
        if NoteNames.isPointNamed(note.name, text: text) {
            retitle(note, to: line, text: text)
            return
        }
        let title = NoteFiles.sanitizedTitle(line)
        guard !title.isEmpty, title != note.title else { return }
        let available = NoteFiles.availableURL(for: title, in: note.url.deletingLastPathComponent())
        let url: URL
        do {
            url = try NoteFiles.rename(note.url, to: available.deletingPathExtension().lastPathComponent)
        } catch {
            // Kept as it is, under its untitled name, and still saving.
            PointLog.problem("couldn't name \(note.id) “\(title)”: \(error.localizedDescription)")
            return
        }
        EditorSession.release(note.url)
        renameImages(of: note, to: url)
        // Windows (a tab still holding it, behind) follow it to its new name.
        let folder = FolderTree.folder(of: note.id)
        replace(note, with: folder.isEmpty ? url.lastPathComponent : folder + "/" + url.lastPathComponent, url: url)
        Task { await reload() }
    }

    /// Renames a note, updating links to it everywhere. Windows showing it follow along.
    func rename(_ note: Note, to title: String) {
        // Saved first; only once it's renamed do its editors stop writing to it. (Let go of
        // first, a rename that failed, say to a name already taken, left the note open but
        // no longer saving.)
        guard saveBeforeMoving([note], "renamed") else { return }
        if NoteNames.isDated(note.name) || NoteNames.isSlug(note.name) {
            guard let text = try? NoteReader.read(contentsOf: note.url) else {
                return Self.showProblem("Couldn’t rename “\(note.title)”", detail: "Point couldn’t read the note.")
            }
            if NoteNames.isPointNamed(note.name, text: text) { return retitle(note, to: title, text: text) }
        }
        do {
            let vaultBeforeRename = notes
            let url = try NoteFiles.rename(note.url, to: title)
            EditorSession.release(note.url)
            untitled[note.id] = nil
            renameImages(of: note, to: url)
            updateLinks(to: note, newTitle: url.deletingPathExtension().lastPathComponent, vault: vaultBeforeRename)
            let folders = note.id.split(separator: "/").dropLast().joined(separator: "/")
            let newID = folders.isEmpty ? url.lastPathComponent : "\(folders)/\(url.lastPathComponent)"
            replace(note, with: newID, url: url)
            Task { await reload() }
        } catch {
            Self.showProblem("Couldn’t rename “\(note.title)”", error)
        }
    }

    /// Every note's file name, lowercase: a new one mustn't be the same (see `NoteFiles.availableNamedURL`).
    private var takenNames: Set<String> { Set(notes.map { $0.name.lowercased() }) }

    /// Gives a note Point named a new title: its `title:` set, and its name following, with any
    /// day it had kept (`2026-11-06-new-title.md`). Links to it are updated, and their
    /// labels too where they were its old title. `text` is the note as it is on disk.
    private func retitle(_ note: Note, to newTitle: String, text: String) {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !title.isEmpty, title != note.title || NoteNames.title(in: text) == nil else { return }
        let retitled = NoteNames.settingTitle(title, in: text)
        do {
            switch try NoteWriter.write(retitled, to: note.url, expecting: text, ifChanged: .report, keepingDate: true) {
            case .saved: break
            default: return Self.showProblem("Couldn’t rename “\(note.title)”", detail: "The note changed while Point was renaming it. Try again.")
            }
        } catch {
            return Self.showProblem("Couldn’t rename “\(note.title)”", error)
        }
        // It has its title now: no longer to be named by its first line when it's left.
        untitled[note.id] = nil
        let vaultBefore = notes
        var url = note.url
        let name = NoteNames.renamed(note.name, to: title, text: text, typeProperty: kinds.property)
        if name != note.name {
            let available = NoteFiles.availableNamedURL(for: name, in: note.url.deletingLastPathComponent(), excluding: note.url, taken: takenNames)
            do {
                url = try NoteFiles.rename(note.url, to: available.deletingPathExtension().lastPathComponent)
            } catch {
                // The title's set; the file keeps its name, which is fine (links still work).
                PointLog.problem("couldn't rename \(note.id) for its new title: \(error.localizedDescription)")
            }
        }
        if url != note.url {
            EditorSession.release(note.url)
            renameImages(of: note, to: url)
        }
        updateLinks(to: note, newTitle: url.deletingPathExtension().lastPathComponent, vault: vaultBefore, retitling: (note.title, title))
        let folder = FolderTree.folder(of: note.id)
        replace(note, with: folder.isEmpty ? url.lastPathComponent : folder + "/" + url.lastPathComponent, url: url, title: title)
        Task { await reload() }
    }

    /// Updates a note's place in the list and tells windows its new ID.
    private func replace(_ note: Note, with newID: Note.ID, url: URL, title: String? = nil) {
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            let name = url.deletingPathExtension().lastPathComponent
            notes[index] = Note(id: newID, url: url, title: title ?? NoteNames.shownTitle(name: name, url: url),
                                modified: note.modified, created: note.created, isDownloaded: true)
        }
        if let start = untitled.removeValue(forKey: note.id) { untitled[newID] = start }
        // What search has learned about it follows it too.
        searchHistory.renamed(from: note.id, to: newID)
        foldMemory?.renamed(from: note.id, to: newID)
        undoHistories.renamed(from: note.id, to: newID)
        versions?.move(from: note.id, to: newID)
        if pendingOpen?.id == note.id { pendingOpen?.id = newID }
        saveSearchHistory()
        // A bookmark follows its note.
        if bookmarks.contains(note.id), let root {
            do {
                try ObsidianBookmarks.rename(note.id, to: newID, vault: root)
            } catch {
                PointLog.problem("couldn't move the bookmark of \(note.id): \(error.localizedDescription)")
            }
            loadBookmarks()
        }
        NotificationCenter.default.post(name: .pointNoteMoved, object: self, userInfo: ["old": note.id, "new": newID])
    }

    /// Moves a note to the vault's trash (its `.trash` folder, whatever Obsidian is set to:
    /// only notes there can be listed and put back), remembering when, and where from.
    /// Returns its name in the trash (to put it back by), or nil if it wasn't moved.
    @discardableResult
    func moveToTrash(_ note: Note) -> String? {
        guard let root, saveBeforeMoving([note], "moved to the trash") else { return nil }
        do {
            let shown = imagesShown(by: note)
            let name = try VaultTrash.move(note.url, vault: root)
            EditorSession.release(note.url)
            untitled[note.id] = nil
            trashRecords[name] = VaultTrash.Record(deleted: Date(), folder: FolderTree.folder(of: note.id), deletedByPoint: true)
            trashImages(shown, withNote: note, trashedAs: name)
            notes.removeAll { $0.id == note.id }
            refreshTrash()
            return name
        } catch {
            Self.showProblem("Couldn’t move “\(note.title)” to the trash", error)
            return nil
        }
    }

    /// Puts back notes just moved to the trash (Undo), by their names there, as `restore`
    /// does, and reads the vault again: the IDs they're back under.
    func putBack(trashed names: [String]) async -> [Note.ID] {
        guard let root else { return [] }
        var urls: [URL] = []
        for name in names {
            guard let item = trashedNotes.first(where: { $0.name == name }) else { continue }
            do {
                urls.append(try VaultTrash.restore(item, vault: root).standardizedFileURL)
                VaultTrash.restore(trashRecords[item.name]?.images ?? [], vault: root)
                trashRecords[item.name] = nil
            } catch {
                errorMessage = "Couldn't put back “\(item.title)”: \(error.localizedDescription)"
            }
        }
        refreshTrash()
        await reload()
        return urls.compactMap { url in notes.first { $0.url.standardizedFileURL == url }?.id }
    }

    /// Undoes the last move to the trash, for the notice's Undo (set by the window that moved
    /// the notes, which puts them back in their tabs).
    var undoTrash: (() -> Void)?

    // MARK: Trash

    /// The notes in the vault's trash, newest first.
    @Published private(set) var trashedNotes: [VaultTrash.Item] = []
    /// How long deleted notes are kept before they go for good.
    @Published var trashRetentionDays: Int = UserDefaults.standard.object(forKey: "trashRetentionDays") as? Int ?? 30 {
        didSet {
            UserDefaults.standard.set(trashRetentionDays, forKey: "trashRetentionDays")
            refreshTrash()
        }
    }

    /// When each note in the trash was deleted, and where from, by its name there: in the
    /// vault for those Point deleted, so the iPhone puts them back where they were too.
    private var trashRecords: [String: VaultTrash.Record] {
        get { trashBook?.all ?? [:] }
        set {
            do {
                try trashBook?.set(newValue)
            } catch {
                PointLog.problem("couldn't keep the trash's records: \(error.localizedDescription)")
            }
        }
    }

    private var trashBook: TrashRecords? {
        guard let root else { return nil }
        let key = "trash." + Self.vaultKey(root)
        return TrashRecords(root: root, loadLocal: { UserDefaults.standard.data(forKey: key) },
                            saveLocal: { UserDefaults.standard.set($0, forKey: key) })
    }

    /// Lists the trash, removing for good the notes Point deleted longer ago than the set
    /// number of days. Notes found there (put there by Obsidian, say) stay until the trash is
    /// emptied, as they would in Obsidian. A note that can't be removed stays listed.
    func refreshTrash() {
        guard let root else { return trashedNotes = [] }
        trashBook?.shareOwn()
        var records = trashRecords
        let now = Date()
        let cutoff = now.addingTimeInterval(-Double(max(trashRetentionDays, 1)) * 86_400)
        let all = VaultTrash.items(in: root, records: records, now: now)
        var removed = Set<String>()
        for item in VaultTrash.expired(all, before: cutoff) {
            do {
                try VaultTrash.delete(item)
                VaultTrash.delete(records[item.name]?.images ?? [], vault: root)
                removed.insert(item.name)
            } catch {
                PointLog.problem("couldn't remove \(item.name) from the trash: \(error.localizedDescription)")
            }
        }
        var items: [VaultTrash.Item] = []
        for item in all where !removed.contains(item.name) {
            if records[item.name] == nil { records[item.name] = VaultTrash.Record(deleted: now, folder: item.folder ?? "", deletedByPoint: false) }
            items.append(item)
        }
        // Forget notes no longer there (emptied or put back elsewhere): those deleted on another
        // device in the last week once they've had time to arrive.
        let names = Set(items.map(\.name))
        records = records.filter { names.contains($0.key) || ($0.value.deletedByPoint && $0.value.deleted > now.addingTimeInterval(-7 * 86_400)) }
        if records != trashRecords { trashRecords = records }
        if items != trashedNotes { trashedNotes = items }
    }

    /// Puts a note back where it was (or at the top level, if its folder is gone).
    func restore(_ item: VaultTrash.Item) {
        guard let root else { return }
        do {
            _ = try VaultTrash.restore(item, vault: root)
            VaultTrash.restore(trashRecords[item.name]?.images ?? [], vault: root)
            trashRecords[item.name] = nil
            refreshTrash()
            Task { await reload() }
        } catch {
            errorMessage = "Couldn't put back “\(item.title)”: \(error.localizedDescription)"
        }
    }

    func deleteForever(_ item: VaultTrash.Item) {
        do {
            try VaultTrash.delete(item)
            if let root { VaultTrash.delete(trashRecords[item.name]?.images ?? [], vault: root) }
            refreshTrash()
            pruneVersions()
        } catch {
            errorMessage = "Couldn't delete “\(item.title)”: \(error.localizedDescription)"
        }
    }

    func emptyTrash() {
        var failed: [String] = []
        var firstError: Error?
        let records = trashRecords
        for item in trashedNotes {
            do {
                try VaultTrash.delete(item)
                if let root { VaultTrash.delete(records[item.name]?.images ?? [], vault: root) }
            } catch {
                failed.append(item.title)
                firstError = firstError ?? error
            }
        }
        refreshTrash()
        pruneVersions()
        if let firstError {
            Self.showProblem("Couldn’t delete \(failed.count == 1 ? "“\(failed[0])”" : "\(failed.count) notes") from the trash", firstError)
        }
    }

    /// Moves a note into a folder ("" is the vault root), keeping links to it working.
    func move(noteID: Note.ID, toFolder folder: String) {
        guard let root, let note = notes.first(where: { $0.id == noteID }),
              FolderTree.folder(of: note.id) != folder, saveBeforeMoving([note], "moved") else { return }
        let vaultBeforeMove = notes
        do {
            let url = try NoteFiles.move(note.url, toFolder: folder.isEmpty ? root : root.appendingPathComponent(folder))
            EditorSession.release(note.url)
            let newID = folder.isEmpty ? url.lastPathComponent : folder + "/" + url.lastPathComponent
            replace(note, with: newID, url: url)
            NotificationCenter.default.post(name: .pointSaveNow, object: self)
            Task.detached(priority: .userInitiated) {
                let result = LinkUpdater.updateLinks(afterMoving: note, to: newID, notes: vaultBeforeMove, root: root)
                await Self.report(result, for: note.title)
                await self.announce(result.updatedNotes.filter { $0 != newID }, to: note.title)
            }
            Task { await reload() }
        } catch {
            Self.showProblem("Couldn’t move “\(note.title)”", error)
        }
    }

    /// Whether `url`, its links followed, is inside `root` (or is `root`, if allowed).
    static func isInside(_ url: URL, _ root: URL, allowingRoot: Bool) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(rootPath + "/") || (allowingRoot && path == rootPath)
    }

    /// Moves a folder, with its notes and folders, into another folder ("" is the vault
    /// root). Open notes save first and keep showing, under their new paths. Links by name,
    /// as Obsidian makes them, keep working; links written as paths aren't rewritten.
    /// Only folders the vault has, both resolving to places inside it: a path dropped from
    /// elsewhere (`../..`, or a link out of the vault) moves nothing.
    func moveFolder(_ path: String, into parent: String) {
        guard let root, !path.isEmpty, FolderTree.parent(of: path) != parent,
              folders.contains(path), parent.isEmpty || folders.contains(parent) else { return }
        let source = root.appendingPathComponent(path)
        let destination = parent.isEmpty ? root : root.appendingPathComponent(parent)
        guard Self.isInside(source, root, allowingRoot: false), Self.isInside(destination, root, allowingRoot: true) else { return }
        let prefix = path + "/"
        let moving = notes.filter { $0.id.hasPrefix(prefix) }
        guard saveBeforeMoving(moving, "moved") else { return }
        do {
            let url = try NoteFiles.moveFolder(source, into: destination)
            moving.forEach { EditorSession.release($0.url) }
            let newPath = parent.isEmpty ? url.lastPathComponent : parent + "/" + url.lastPathComponent
            for note in moving {
                let newID = newPath + "/" + note.id.dropFirst(prefix.count)
                replace(note, with: newID, url: root.appendingPathComponent(newID))
            }
            // Pins to the folder, or to folders inside it, follow it.
            let moved = pins.map { pin -> SidebarPlace in
                guard case .folder(let pinned) = pin, pinned == path || pinned.hasPrefix(prefix) else { return pin }
                return .folder(newPath + pinned.dropFirst(path.count))
            }
            if moved != pins {
                pins = moved
                UserDefaults.standard.set(pins.map(\.key), forKey: "pins." + Self.vaultKey(root))
            }
            // Its icon, and the filters saved in it.
            changeSidebar("Couldn’t keep the folder’s icon and filters") { _ = $0.movingFolder(path, to: newPath) }
            NotificationCenter.default.post(name: .pointFolderMoved, object: self, userInfo: ["old": path, "new": newPath])
            Task { await reload() }
        } catch {
            Self.showProblem("Couldn’t move “\(FolderTree.name(of: path))”", error)
        }
    }

    /// Points every link to `note` at its new title, in the background. Open notes save
    /// first, and pick up the rewritten links through the vault watcher.
    private func updateLinks(to note: Note, newTitle: String, vault: [Note], retitling: (from: String, to: String)? = nil) {
        NotificationCenter.default.post(name: .pointSaveNow, object: self)
        Task.detached(priority: .userInitiated) {
            let result = LinkUpdater.updateLinks(to: note, newTitle: newTitle, notes: vault, retitling: retitling)
            await Self.report(result, for: note.title)
            await self.announce(result.updatedNotes.filter { $0 != note.id }, to: newTitle)
        }
    }

    // MARK: Changes across the vault

    /// What's renamed across the vault: a property, one of its values, or a tag.
    enum VaultRename: Identifiable, Equatable {
        case property(String)
        case value(property: String, value: String)
        case tag(String)

        var id: String {
            switch self {
            case .property(let name): "property:" + name
            case .value(let name, let value): "value:" + name + "\u{1F}" + value
            case .tag(let tag): "tag:" + tag
            }
        }

        /// The name as it is now.
        var current: String {
            switch self {
            case .property(let name): name
            case .value(_, let value): value
            case .tag(let tag): tag
            }
        }

        /// Which notes it may be in, as the index finds them.
        /// The tag it renames, by its own case or as a value of `tags`.
        var tag: String? {
            switch self {
            case .tag(let tag): tag
            case .value(let name, let value) where ["tags", "tag"].contains(name.lowercased()): value
            default: nil
            }
        }

        var query: NoteQuery {
            switch self {
            case .property(let name): NoteQuery([.property(name, .exists)])
            case .value(let name, let value) where ["tags", "tag"].contains(name.lowercased()): NoteQuery([.tag(value)])
            case .value(let name, let value): NoteQuery([.property(name, .equals(value))])
            case .tag(let tag): NoteQuery([.tag(tag)])
            }
        }
    }

    /// The last change made across the vault, until undone or another is made.
    @Published private(set) var lastVaultChange: VaultChange?
    /// "Renamed “status” to “state” in 12 notes", shown for a moment, with Undo.
    @Published var vaultChangeNotice: VaultChangeNotice?

    struct VaultChangeNotice: Identifiable, Equatable {
        let id = UUID()
        let text: String
        /// Whether it can still be undone.
        var canUndo: Bool
        var symbol = "checkmark.circle"
        /// Its Undo puts back notes moved to the trash (`undoTrash`), not a change across the vault.
        var undoesTrash = false
        /// Its Undo puts back the topic tree (`undoTopicChange`).
        var undoesTopics = false
        /// Still under way (clipping a page): shown with a spinner until replaced.
        var isWorking = false
        /// Shown longer, to be read (a note changed on two devices).
        var isWarning = false
    }

    /// Renames a property, a value or a tag in every note that has it, as one change that can
    /// be undone. Open notes are saved first, and pick the change up from their files.
    func rename(_ rename: VaultRename, to newName: String) {
        let new = rename.tag == nil ? newName.trimmingCharacters(in: .whitespaces) : TopicTree.cleaned(newName)
        guard let index, !new.isEmpty, new != rename.current else { return }
        NotificationCenter.default.post(name: .pointSaveNow, object: self)
        let byID = notesByID
        let generation = vaultGeneration
        let label: String = switch rename {
        case .property: "Renamed the property “\(rename.current)” to “\(new)”"
        case .value(_, let value): "Changed “\(PropertyValueText.shown(value))” to “\(PropertyValueText.shown(new))”"
        case .tag(let tag): "Renamed #\(tag) to #\(new)"
        }
        Task {
            // The notes it's in, from the index; each is read again before it's changed.
            let ids = (try? await index.notes(matching: rename.query)) ?? []
            let candidates = ids.compactMap { byID[$0] }
            let change = await Task.detached(priority: .userInitiated) {
                VaultChanges.apply(label, to: candidates) { text in
                    switch rename {
                    case .property(let name): try VaultChanges.renamingProperty(name, to: new, in: text)
                    case .value(let name, let value) where ["tags", "tag"].contains(name.lowercased()):
                        VaultChanges.renamingTag(value, to: new, in: text)
                    case .value(let name, let value): VaultChanges.renamingValue(value, to: new, ofProperty: name, in: text)
                    case .tag(let tag): VaultChanges.renamingTag(tag, to: new, in: text)
                    }
                }
            }.value
            guard generation == vaultGeneration else { return }
            if case .property(let name) = rename, !change.edits.isEmpty { renamePropertyType(name, to: new) }
            topicsBeforeRename = nil
            if let old = rename.tag {
                let before = topicTree
                topicRenamed(old, to: new)
                topicsBeforeRename = (old, new, before, topicTree)
            }
            lastVaultChange = change.edits.isEmpty ? nil : change
            let count = change.edits.count
            vaultChangeNotice = VaultChangeNotice(text: count == 0 ? "Nothing to change" : "\(label) in \(count == 1 ? "1 note" : "\(count) notes")",
                                                  canUndo: count > 0)
            Self.report(change)
            Task { await reload() }
        }
    }

    /// Undoes the last change across the vault, in the notes not changed since.
    func undoLastVaultChange() {
        guard let change = lastVaultChange else { return }
        lastVaultChange = nil
        NotificationCenter.default.post(name: .pointSaveNow, object: self)
        Task {
            let missed = await Task.detached(priority: .userInitiated) { VaultChanges.undo(change) }.value
            if let renamed = topicsBeforeRename {
                if topicTree == renamed.after { changeTopics("Couldn’t put the tag back where it was") { $0 = renamed.before } }
                // (One that joined another tag is told apart again only by the notes themselves.)
                if !renamed.before.contains(renamed.new) { renameKnownTag(renamed.new, to: renamed.old) }
                NotificationCenter.default.post(name: .pointNoteMoved, object: self, userInfo: ["old": Subject.tag(renamed.new).pageID, "new": Subject.tag(renamed.old).pageID])
            }
            topicsBeforeRename = nil
            vaultChangeNotice = VaultChangeNotice(text: missed.isEmpty ? "Undone" : "Undone, except in \(missed.count == 1 ? "1 note" : "\(missed.count) notes") changed since",
                                                  canUndo: false)
            Task { await reload() }
        }
    }

    /// Says which notes a change across the vault left alone, and why.
    private static func report(_ change: VaultChange) {
        let missed = change.skippedNotes + change.unreadNotes
        guard !missed.isEmpty || !change.clashingNotes.isEmpty else { return }
        func names(_ ids: [String]) -> String {
            ids.prefix(8).map { "• " + ($0 as NSString).deletingPathExtension }.joined(separator: "\n") + (ids.count > 8 ? "\n…and \(ids.count - 8) more" : "")
        }
        var detail = ""
        if !change.clashingNotes.isEmpty {
            detail += "These notes already have a property with the new name, so they were left as they are:\n\n\(names(change.clashingNotes))"
        }
        if !missed.isEmpty {
            if !detail.isEmpty { detail += "\n\n" }
            detail += "These notes were changed while Point was updating them, or aren’t downloaded from iCloud yet:\n\n\(names(missed))"
        }
        showProblem("Some notes weren’t changed", detail: detail)
    }

    /// Notes whose links were just updated after a rename or move, shown for a moment.
    struct LinkUpdate: Identifiable, Equatable {
        let id = UUID()
        /// The note the links lead to, by its new name.
        let title: String
        let notes: [Note.ID]
    }

    @Published var linkUpdate: LinkUpdate?

    private func announce(_ notes: [Note.ID], to title: String) {
        guard !notes.isEmpty else { return }
        linkUpdate = LinkUpdate(title: title, notes: notes)
    }

    /// Says which notes' links couldn't be updated, so none are left pointing at the old
    /// name without anyone knowing.
    private static func report(_ result: LinkUpdater.Result, for title: String) {
        let missed = result.skippedNotes + result.unreadNotes
        guard !missed.isEmpty else { return }
        PointLog.problem("links to \(title) not updated in \(result.skippedNotes) (changed while updating) and \(result.unreadNotes) (unreadable)")
        let alert = NSAlert()
        alert.messageText = "Some links to “\(title)” weren’t updated"
        let names = missed.prefix(8).map { "• " + ($0 as NSString).deletingPathExtension }.joined(separator: "\n")
        alert.informativeText = """
            These notes were changed while Point was updating them, or aren’t downloaded from \
            iCloud yet, so they may still link to the old place:

            \(names)\(missed.count > 8 ? "\n…and \(missed.count - 8) more" : "")
            """
        alert.runModal()
    }

    /// Saves the open edits of notes about to be moved or deleted. If any can't be saved, says
    /// so and returns false, and nothing is moved: moved anyway, their edits would be lost.
    private func saveBeforeMoving(_ notes: [Note], _ action: String) -> Bool {
        let unsaved = notes.filter { !EditorSession.save($0.url) }
        guard let first = unsaved.first else { return true }
        Self.showProblem(unsaved.count == 1 ? "“\(first.title)” wasn’t \(action)" : "\(unsaved.count) notes weren’t \(action)",
                         detail: "Point couldn’t save the changes to \(unsaved.count == 1 ? "it" : "them") first. Your changes are kept.")
        return false
    }

    /// The headings and list items folded in each note of the vault open (see `FoldMemory`).
    var foldMemory: FoldMemory? {
        guard let root else { return nil }
        let key = Self.vaultKey(root)
        if foldMemoryKey != key {
            foldMemoryStore = FoldMemory(vaultKey: key)
            foldMemoryKey = key
        }
        return foldMemoryStore
    }
    private var foldMemoryStore: FoldMemory?
    private var foldMemoryKey: String?

    /// Each note's undo, while Point is open.
    let undoHistories = UndoHistories()

    /// Notes of the vault open as they were before they changed here, to put back (File ›
    /// Earlier Versions).
    var versions: VersionKeeper? {
        guard let root else { return nil }
        let key = Self.vaultKey(root)
        if versionsKey != key {
            versionsStore = VersionKeeper(vaultKey: key)
            versionsKey = key
            hasPrunedVersions = false
        }
        return versionsStore
    }
    private var versionsStore: VersionKeeper?
    private var versionsKey: String?
    private var hasPrunedVersions = false

    /// Versions of notes deleted for good go with them. (Not while the vault reads as empty.)
    private func pruneVersions() {
        guard let root, let versions, !notes.isEmpty else { return }
        hasPrunedVersions = true
        versions.keepOnly(Set(notes.map(\.id)), trashIn: root, records: trashRecords)
    }

    /// Where edits that can't be saved are kept, outside the vault.
    var drafts: NoteDrafts? {
        guard let root else { return nil }
        let storage = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Point/Drafts", isDirectory: true)
        return NoteDrafts(storage: storage, vaultKey: Self.vaultKey(root))
    }

    /// A note closed with edits that couldn't be saved: they're kept, and offered when it's
    /// next opened.
    func reportUnsaved(_ note: Note) {
        Self.showProblem("Your changes to “\(note.title)” couldn’t be saved",
                         detail: "They’re kept, and Point will offer them when you open the note again.")
    }

    /// Says something went wrong, over the window in front (or on its own, with none).
    static func showProblem(_ message: String, _ error: Error? = nil, detail: String? = nil) {
        PointLog.problem("\(message)\(error.map { ": \($0.localizedDescription)" } ?? "")")
        #if DEBUG
        // `-PointNoAlerts YES`: to the trace instead, for tests run in the background.
        if UserDefaults.standard.bool(forKey: "PointNoAlerts") { return Trace.mark("alert: \(message)") }
        #endif
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = message
            alert.informativeText = detail ?? error?.localizedDescription ?? ""
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
    }

    /// Creates the note a link points to but which doesn't exist yet, and returns its ID.
    func createLinkedNote(named target: String) -> Note.ID? {
        guard let root else { return nil }
        let name = target.split(separator: "#").first.map(String.init) ?? target
        let title = NoteFiles.sanitizedTitle((name as NSString).lastPathComponent)
        guard !title.isEmpty, let url = try? NoteFiles.create(title: title, in: root) else { return nil }
        let note = Note(id: url.lastPathComponent, url: url, title: url.deletingPathExtension().lastPathComponent,
                        modified: Date(), created: Date(), isDownloaded: true)
        add(note)
        return note.id
    }

    /// What goes between `[[` and `]]` for a link to the note with this title: its name, and
    /// for a note Point named (whose name isn't its title), the title as the link's label,
    /// `2026-11-06-questions|Questions?`, which reads well in any app.
    func linkText(forTitle title: String) -> String {
        guard let note = notes.first(where: { $0.title == title }) ?? notes.first(where: { $0.title.lowercased() == title.lowercased() }) else { return title }
        return LinkResolver.linkText(for: note)
    }

    /// Note titles for completing a `[[wikilink]]`: names starting with the typed text first,
    /// then names with a word starting with it, then names containing it anywhere.
    func titleSuggestions(for partial: String) -> [String] {
        let query = partial.lowercased().trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            return Array(notes.sorted(by: .modified).prefix(20).map(\.title))
        }
        let index = titleIndex ?? notes.map { note in
            let lowered = note.title.lowercased()
            return (note.title, lowered, lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }))
        }
        titleIndex = index
        var ranked: [(title: String, rank: Int)] = []
        for entry in index {
            if entry.lowered.hasPrefix(query) {
                ranked.append((entry.title, 0))
            } else if entry.words.contains(where: { $0.hasPrefix(query) }) {
                ranked.append((entry.title, 1))
            } else if entry.lowered.contains(query) {
                ranked.append((entry.title, 2))
            }
        }
        ranked.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.title.count < $1.title.count }
        var seen = Set<String>()
        var titles: [String] = []
        for entry in ranked where titles.count < 20 && seen.insert(entry.title.lowercased()).inserted {
            titles.append(entry.title)
        }
        return titles
    }

    // MARK: Daily notes and templates

    /// Today's daily note, created (from its template, if one is set) if needed.
    func todaysNote() -> Note.ID? {
        guard let root else { return nil }
        let url = Templates.dailyNoteURL(in: root, settings: settings)
        if let existing = notes.first(where: { $0.url.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path }) {
            return existing.id
        }
        do {
            let title = url.deletingPathExtension().lastPathComponent
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let text = Templates.dailyNoteText(title: title, in: root, settings: settings)
            try FileIDs.create(Data(text.utf8), at: url)
            let id = String(url.resolvingSymlinksInPath().path.dropFirst(root.resolvingSymlinksInPath().path.count + 1))
            add(Note(id: id, url: url, title: title, modified: Date(), created: Date(), isDownloaded: true))
            return id
        } catch {
            errorMessage = "Couldn't create today's note: \(error.localizedDescription)"
            return nil
        }
    }

    /// Changes one of the settings Point shares with Obsidian (in `.obsidian/`), for both apps.
    func setObsidianSetting(_ key: ObsidianSettings.Key, to value: String?) {
        guard let root else { return }
        do {
            try ObsidianSettings.set(key, to: value, vault: root)
            objectWillChange.send()
            settings = ObsidianSettings.load(vault: root)
        } catch {
            Self.showProblem("Couldn’t change the setting", error)
        }
    }

    /// The vault's folders, by path, for choosing one.
    var folderPaths: [String] {
        folderTree.noteCounts.keys.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// A new template, in the templates folder, opened in the window in front.
    func createTemplate() {
        guard !settings.templatesFolder.isEmpty, let id = createNote(inFolder: settings.templatesFolder, dated: false) else { return NSSound.beep() }
        activeWindow?.selection = id
    }

    /// The templates in the vault's templates folder.
    var templates: [(name: String, url: URL)] {
        root.map { Templates.available(in: $0, settings: settings) } ?? []
    }

    /// What a plain new note in a folder starts with: the folder's template, filled in, or
    /// nothing if it has none (see `SidebarSettings.templateURL`).
    func startingText(inFolder folder: String, titled title: String?) -> String {
        // (The templates folder is only looked in for a folder that has a template.)
        guard sidebar.template(forNewNotesIn: folder) != nil else { return "" }
        guard let url = sidebar.templateURL(forNewNotesIn: folder, among: templates, templatesFolder: settings.templatesFolder) else { return "" }
        do {
            return Templates.render(try NoteReader.read(contentsOf: url), title: title ?? "", settings: settings)
        } catch {
            PointLog.problem("couldn't read the template of \(folder): \(error.localizedDescription)")
            return ""
        }
    }

    /// Whether a folder's new notes can be given a template: not in the templates folder.
    func canHaveTemplate(_ folder: String) -> Bool {
        let own = settings.templatesFolder
        return !folder.isEmpty && !own.isEmpty && folder != own && !folder.hasPrefix(own + "/")
    }

    func setTemplate(_ name: String?, ofFolder folder: String) {
        changeSidebar("Couldn’t change the folder’s template") { $0.setLook(of: folder) { $0.template = name } }
    }

    // MARK: Display settings (shared by every window)

    /// Narrowing the window past a width hides the sidebar, and widening it again brings it
    /// back. On unless turned off.
    @Published var autoHidesSidebar = UserDefaults.standard.object(forKey: "autoHidesSidebar") == nil || UserDefaults.standard.bool(forKey: "autoHidesSidebar") {
        didSet { UserDefaults.standard.set(autoHidesSidebar, forKey: "autoHidesSidebar") }
    }
    /// In groups unless chosen otherwise, or unless dates were turned off (when they were on
    /// or off, before they could be grouped).
    @Published var listDateStyle = VaultModel.ListDateStyle(rawValue: UserDefaults.standard.string(forKey: "listDateStyle") ?? "")
        ?? (UserDefaults.standard.object(forKey: "showsDateInList") as? Bool == false ? .off : .groups) {
        didSet {
            UserDefaults.standard.set(listDateStyle.rawValue, forKey: "listDateStyle")
            if listDateStyle == .groups { Task { await refreshDays() } }
        }
    }
    /// The places chosen to be sorted by day, or not to be (see `sortsByDay`).
    @Published var placesByDay = UserDefaults.standard.dictionary(forKey: "placesByDay") as? [String: Bool] ?? [:] {
        didSet { UserDefaults.standard.set(placesByDay, forKey: "placesByDay") }
    }
    /// The day each note's `date` gives, for a list by day: from the index, after each change to it.
    @Published private(set) var daysByNote: [Note.ID: Date] = [:] { didSet { listVersion += 1 } }

    private func refreshDays() async {
        guard listDateStyle == .groups, let index else { return }
        let generation = vaultGeneration
        guard let values = try? await index.propertyValues(named: ["date"]) else { return }
        let days = await Task.detached(priority: .utility) {
            values.compactMapValues { $0["date"]?.lazy.compactMap { PropertyDate.parse($0)?.date }.first }
        }.value
        if generation == vaultGeneration, days != daysByNote { daysByNote = days }
    }
    @Published var listDate = VaultModel.ListDate(rawValue: UserDefaults.standard.string(forKey: "listDate") ?? "") ?? .edited {
        didSet { UserDefaults.standard.set(listDate.rawValue, forKey: "listDate") }
    }
    /// Whether the sidebar lists Bookmarks beside All Notes and the trash. (Bookmarked notes
    /// still come first in the palette.)
    @Published var showsBookmarksInSidebar = UserDefaults.standard.bool(forKey: "showsBookmarksInSidebar") {
        didSet { UserDefaults.standard.set(showsBookmarksInSidebar, forKey: "showsBookmarksInSidebar") }
    }
    /// Whether notes show their word count in a bottom corner (View › Show Word Count).
    @Published var showsWordCount = UserDefaults.standard.bool(forKey: "showsWordCount") {
        didSet { UserDefaults.standard.set(showsWordCount, forKey: "showsWordCount") }
    }
    /// Whether notes mark spaces, tabs, line breaks and odd invisible characters (View ›
    /// Show Invisibles; see `Invisibles`). For every note, kept between launches.
    @Published var showsInvisibles = UserDefaults.standard.bool(forKey: "showsInvisibles") {
        didSet { UserDefaults.standard.set(showsInvisibles, forKey: "showsInvisibles") }
    }
    /// Whether the sidebar lists All Notes (every note, in one list).
    @Published var showsAllNotesInSidebar = UserDefaults.standard.object(forKey: "showsAllNotesInSidebar") == nil || UserDefaults.standard.bool(forKey: "showsAllNotesInSidebar") {
        didSet { UserDefaults.standard.set(showsAllNotesInSidebar, forKey: "showsAllNotesInSidebar") }
    }
    /// Whether the sidebar lists the vault's folders.
    @Published var showsFoldersInSidebar = UserDefaults.standard.object(forKey: "showsFoldersInSidebar") == nil || UserDefaults.standard.bool(forKey: "showsFoldersInSidebar") {
        didSet { UserDefaults.standard.set(showsFoldersInSidebar, forKey: "showsFoldersInSidebar") }
    }
    @Published var showsTagsInSidebar = UserDefaults.standard.object(forKey: "showsTagsInSidebar") == nil || UserDefaults.standard.bool(forKey: "showsTagsInSidebar") {
        didSet { UserDefaults.standard.set(showsTagsInSidebar, forKey: "showsTagsInSidebar") }
    }
    /// Whether the sidebar lists Recent: the notes opened lately on this Mac, newest first.
    @Published var showsRecentInSidebar = UserDefaults.standard.object(forKey: "showsRecentInSidebar") == nil || UserDefaults.standard.bool(forKey: "showsRecentInSidebar") {
        didSet { UserDefaults.standard.set(showsRecentInSidebar, forKey: "showsRecentInSidebar"); listVersion += 1 }
    }
    /// Whether the sidebar lists the templates and attachments folders. (Templates are also
    /// in Settings › Templates; either folder is still in Browse Folders.)
    @Published var showsTemplatesInSidebar = UserDefaults.standard.object(forKey: "showsTemplatesInSidebar") == nil || UserDefaults.standard.bool(forKey: "showsTemplatesInSidebar") {
        didSet { UserDefaults.standard.set(showsTemplatesInSidebar, forKey: "showsTemplatesInSidebar"); listVersion += 1 }
    }
    @Published var showsAttachmentsInSidebar = UserDefaults.standard.object(forKey: "showsAttachmentsInSidebar") == nil || UserDefaults.standard.bool(forKey: "showsAttachmentsInSidebar") {
        didSet { UserDefaults.standard.set(showsAttachmentsInSidebar, forKey: "showsAttachmentsInSidebar"); listVersion += 1 }
    }
    /// The templates and attachments folders the sidebar shows, as chosen in Settings.
    var shownSpecialFolders: [(kind: SpecialFolder, path: String)] {
        specialFolders.filter { $0.kind == .templates ? showsTemplatesInSidebar : showsAttachmentsInSidebar }
    }
    /// Whether notes in lists show the line under the title their kind gives them (its
    /// `detail` in the kinds file).
    @Published var showsDetailInList = UserDefaults.standard.object(forKey: "showsDetailInList") == nil || UserDefaults.standard.bool(forKey: "showsDetailInList") {
        didSet { UserDefaults.standard.set(showsDetailInList, forKey: "showsDetailInList"); listVersion += 1 }
    }

    /// How many notes Recent lists.
    static let recentLimit = 30
    /// The notes opened lately on this Mac, the newest first.
    var recentNotes: [Note] {
        if let recentCache { return recentCache }
        let recent = Array(searchHistory.recentlyOpened.lazy.compactMap { self.notesByID[$0] }.prefix(Self.recentLimit))
        recentCache = recent
        return recent
    }
    /// Recent, worked out once until a note is opened or notes change.
    private var recentCache: [Note]?
    /// Types, once the vault has kinds of note.
    @Published var showsTypesInSidebar = UserDefaults.standard.object(forKey: "showsTypesInSidebar") == nil || UserDefaults.standard.bool(forKey: "showsTypesInSidebar") {
        didSet { UserDefaults.standard.set(showsTypesInSidebar, forKey: "showsTypesInSidebar") }
    }
    /// Whether Lists (every list note) is in the sidebar, under Bookmarks.
    @Published var showsListsInSidebar = UserDefaults.standard.bool(forKey: "showsListsInSidebar") {
        didSet { UserDefaults.standard.set(showsListsInSidebar, forKey: "showsListsInSidebar") }
    }
    /// The types chosen in Settings to have a place of their own in the sidebar, under
    /// Bookmarks. Until chosen, those with no folder of their own (a type with one is reached
    /// through its folder): Meeting, say, which is spread across many.
    @Published var sidebarKindNames: [String]? = UserDefaults.standard.stringArray(forKey: "sidebarKinds") {
        didSet { UserDefaults.standard.set(sidebarKindNames, forKey: "sidebarKinds") }
    }
    var shownSidebarKinds: [NoteKinds.Kind] {
        guard let names = sidebarKindNames else { return kinds.kinds.filter { $0.folder == nil } }
        let chosen = Set(names.map { $0.lowercased() })
        return kinds.kinds.filter { chosen.contains($0.name.lowercased()) }
    }
    func showsInSidebar(_ kind: NoteKinds.Kind) -> Bool { shownSidebarKinds.contains(kind) }
    func setShowsInSidebar(_ kind: NoteKinds.Kind, _ shows: Bool) {
        var names = shownSidebarKinds.map(\.name).filter { $0.lowercased() != kind.name.lowercased() }
        if shows { names.append(kind.name) }
        sidebarKindNames = names
    }
    /// The properties the sidebar lists, each with its values, in the order they were chosen:
    /// none at first.
    @Published var sidebarProperties = UserDefaults.standard.stringArray(forKey: "sidebarProperties") ?? [] {
        didSet { UserDefaults.standard.set(sidebarProperties, forKey: "sidebarProperties") }
    }

    /// Whether the sidebar lists a property, whatever its case.
    func showsInSidebar(property name: String) -> Bool {
        sidebarProperties.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Lists a property in the sidebar, or stops.
    func setShowsInSidebar(property name: String, _ shows: Bool) {
        sidebarProperties.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        if shows { sidebarProperties.append(name) }
    }

    /// The properties the sidebar lists that notes still have, as most notes spell them.
    var shownSidebarProperties: [String] {
        sidebarProperties.compactMap { name in propertySummaries.first { $0.id == name.lowercased() }?.name }
    }

    /// A property's values for the sidebar: by name, as they're shown, each once.
    func sidebarValues(of name: String) -> [String] {
        propertyValueList(name).map(\.value)
            .filter { !PropertyValueText.shown($0).trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { PropertyValueText.shown($0).localizedStandardCompare(PropertyValueText.shown($1)) == .orderedAscending }
    }

    /// The note a property's value links to (`[[Topic]]`), if it's a link to one.
    func linkedNote(ofValue value: String) -> Note? {
        guard let target = PropertyLink.linkedName(value) else { return nil }
        return linkResolver.resolve(wikiTarget: target, from: "")
    }
    @Published var showsTagsInList = UserDefaults.standard.bool(forKey: "showsTagsInList") {
        didSet {
            UserDefaults.standard.set(showsTagsInList, forKey: "showsTagsInList")
            if showsTagsInList { refreshTags() }
        }
    }
    /// The body's size and line height, and each heading's size and style.
    /// (Kept under a new name since the lighter look, so sizes chosen for the one before don't
    /// carry over. They're still there, as "typography".)
    @Published var typography: Typography = UserDefaults.standard.data(forKey: "noteTypography")
        .flatMap { try? JSONDecoder().decode(Typography.self, from: $0) } ?? .usual {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(typography), forKey: "noteTypography") }
    }
    /// A note's title, and a tag's page's, in points.
    @Published var noteTitleSize: Double = UserDefaults.standard.object(forKey: "noteTitleSize") as? Double ?? VaultStore.usualTitleSize {
        didSet { UserDefaults.standard.set(noteTitleSize, forKey: "noteTitleSize") }
    }
    static let usualTitleSize = 18.0
    /// The type as notes are drawn: as set in Settings, with the look's marks.
    var noteTypography: Typography { LightLook.now.typography(from: typography) }
    /// The widest a note's text column gets, in points (Settings › Text). Wider windows
    /// centre it.
    @Published var textColumnWidth: Double = UserDefaults.standard.object(forKey: "textColumnWidth") as? Double ?? 720 {
        didSet { UserDefaults.standard.set(textColumnWidth, forKey: "textColumnWidth") }
    }
    static let textColumnWidths: ClosedRange<Double> = 480...1200
    @Published var textScale: Double = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(textScale, forKey: "textScale") }
    }
    /// The saved sidebar layout. The draft "Minimal" layout became "one column, with the
    /// sidebar hidden", so a saved Minimal turns into just that.
    private static func savedBrowsingStyle() -> VaultModel.BrowsingStyle {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "browsingStyle") == "minimal" {
            defaults.set(VaultModel.BrowsingStyle.singleColumn.rawValue, forKey: "browsingStyle")
            defaults.set(false, forKey: "showsNoteList")
        }
        return VaultModel.BrowsingStyle(rawValue: defaults.string(forKey: "browsingStyle") ?? "") ?? .singleColumn
    }

    @Published var browsingStyle = VaultStore.savedBrowsingStyle() {
        didSet { UserDefaults.standard.set(browsingStyle.rawValue, forKey: "browsingStyle") }
    }
    /// How folders and tags are sorted, in both layouts.
    @Published var tagOrder = VaultModel.TagOrder(rawValue: UserDefaults.standard.string(forKey: "tagOrder") ?? "") ?? .name {
        didSet { UserDefaults.standard.set(tagOrder.rawValue, forKey: "tagOrder") }
    }
    /// How tightly the sidebar's rows are packed, in both layouts.
    @Published var sidebarDensity = VaultModel.SidebarDensity(rawValue: UserDefaults.standard.string(forKey: "sidebarDensity") ?? "") ?? .comfortable {
        didSet { UserDefaults.standard.set(sidebarDensity.rawValue, forKey: "sidebarDensity") }
    }

    func makeTextBigger() { textScale = min(textScale + 0.1, 2.5) }
    func makeTextSmaller() { textScale = max(textScale - 0.1, 0.6) }

    // MARK: Tags

    /// Each note's tags, read from its file in the background while tags are shown in the list.
    @Published private(set) var tagsByNote: [Note.ID: [String]] = [:] { didSet { listVersion += 1 } }
    private var tagsReadAt: [Note.ID: Date] = [:]
    /// Every note's tags, from the search index (which keeps them between launches).
    @Published private(set) var indexedTags: [Note.ID: [String]] = [:] { didSet { listVersion += 1 } }
    @Published private(set) var tagTree = TagTree(tagsByNote: [])

    /// Reads tags for notes that are new or changed since they were last read.
    func refreshTags() {
        Trace.mark("refreshTags called")
        guard showsTagsInList else { return }
        let stale = notes.filter { $0.isDownloaded && tagsReadAt[$0.id] != $0.modified }
        guard !stale.isEmpty else { return }
        let generation = vaultGeneration
        Task {
            let read = await Task.detached(priority: .utility) {
                stale.map { note in (note, (try? NoteReader.read(contentsOf: note.url)).map(NoteTags.tags(in:))) }
            }.value
            guard generation == vaultGeneration else { return }
            // In one change: set note by note, the published dictionary sent thousands of
            // changes (and could copy itself for each), holding up the main thread for half a
            // second a few seconds after launch. A note that couldn't be read keeps the tags it
            // had, and is read again next time (taken as having none, it lost them until it
            // next changed).
            var updated = tagsByNote
            for case let (note, tags?) in read {
                updated[note.id] = tags
                tagsReadAt[note.id] = note.modified
            }
            tagsByNote = updated
            Trace.mark("tagsByNote updated: \(read.count) notes read")
        }
    }

    /// A note's tags for the list: read from its file, or (until that's done, as at launch)
    /// from the search index.
    func listTags(for id: Note.ID) -> [String] {
        tagsByNote[id] ?? indexedTags[id] ?? []
    }

    // MARK: Images

    /// Where the image an embed in the note `noteID` names is, if it's in the vault and here
    /// (one still in iCloud is fetched, and shown once it's arrived).
    /// The vault's image an embed or link in the note `noteID` names.
    func resolveImage(_ target: String, from noteID: Note.ID) -> VaultImage? {
        guard let root else { return nil }
        return VaultImages.resolve(target, from: noteID, images: imagesByName, root: root)
    }

    func imageURL(for target: String, from noteID: Note.ID) -> URL? {
        if WebImageCache.isWeb(target) { return webImageURL(target) }
        guard let root, let image = VaultImages.resolve(target, from: noteID, images: imagesByName, root: root) else { return nil }
        guard image.isDownloaded else {
            try? FileManager.default.startDownloadingUbiquitousItem(at: image.url)
            return nil
        }
        return image.url
    }

    // MARK: Images from the web

    /// Whether notes show their margin, where there's room for it (see `RelatedMargin`): for
    /// every note and window, as last left.
    @Published var showsMargin = UserDefaults.standard.object(forKey: "showsMargin") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsMargin, forKey: "showsMargin") }
    }
    /// Whether a note's heading leaves out the day its name starts with, when the line under it
    /// shows it. Being tried: to take it out, remove this, its switch in Settings and `dayBelow`.
    @Published var leavesDateOutOfHeadings = UserDefaults.standard.bool(forKey: "leavesDateOutOfHeadings") {
        didSet { UserDefaults.standard.set(leavesDateOutOfHeadings, forKey: "leavesDateOutOfHeadings") }
    }
    /// Whether images on the web that notes show are loaded and shown.
    @Published var showsWebImages = UserDefaults.standard.object(forKey: "showsWebImages") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsWebImages, forKey: "showsWebImages")
            imagesArrived()
        }
    }
    /// Web images being loaded, and those that couldn't be (not tried again until next launch).
    private var webImagesLoading: Set<URL> = []
    private var webImagesFailed: Set<URL> = []
    private var isRestyleQueued = false

    /// The kept copy of a web image, or nil while it's loaded (in the background, its notes
    /// restyled once it's here) or if it can't be.
    private func webImageURL(_ target: String) -> URL? {
        guard showsWebImages, let address = URL(string: target) ?? target.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init) else { return nil }
        let cache = WebImageCache.standard
        if let file = cache.cached(address) { return file }
        guard !webImagesLoading.contains(address), !webImagesFailed.contains(address) else { return nil }
        webImagesLoading.insert(address)
        Task {
            do {
                _ = try await cache.load(address)
                imagesArrived()
            } catch {
                webImagesFailed.insert(address)
                Trace.mark("web image not loaded: \(address.host() ?? "") \(error)")
            }
            webImagesLoading.remove(address)
        }
        return nil
    }

    /// Restyles open notes, once, for images that have just arrived.
    private func imagesArrived() { embedsChanged() }

    /// Restyles notes, soon, for what they embed: images loaded, lists that need more room.
    private func embedsChanged() {
        guard !isRestyleQueued else { return }
        isRestyleQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            isRestyleQueued = false
            objectWillChange.send()
            notesGeneration += 1
            NotificationCenter.default.post(name: .pointEmbedsChanged, object: self)
        }
    }

    /// Saves an image pasted or dropped into a note, named after it, in the attachment folder
    /// Obsidian is set to. Returns its name, for the embed.
    func saveImage(_ data: Data, type: UTType?, for note: Note) -> String? {
        guard let root else { return nil }
        do {
            let image = try VaultImages.save(data, type: type, forNote: note, vault: root, setting: settings.attachmentFolder)
            images.append(image)
            return image.name
        } catch {
            Self.showProblem("Couldn’t add the image to “\(note.title)”", error)
            return nil
        }
    }

    /// Images just saved in the vault by Point, before the watcher reports them.
    func add(_ new: [VaultImage]) {
        let known = Set(images.map(\.path))
        let added = new.filter { !known.contains($0.path) }
        if !added.isEmpty { images.append(contentsOf: added) }
    }

    /// The notes that show or link to an image, as the index knows them, by title.
    func notesShowing(_ image: VaultImage) async -> [Note] {
        guard let index, let links = try? await index.linking(to: image.name) else { return [] }
        let ids = Set(links.map(\.note))
        return notes.filter { ids.contains($0.id) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Renames an image (`name` without its extension, which it keeps), and its embeds in every
    /// note that shows it. Tabs showing it follow. Returns it renamed, or nil if it couldn't be.
    @discardableResult
    func renameImage(_ image: VaultImage, to name: String) -> VaultImage? {
        let stem = NoteFiles.sanitizedTitle(name)
        let ext = (image.name as NSString).pathExtension
        let newName = ext.isEmpty ? stem : stem + "." + ext
        guard !stem.isEmpty, newName != image.name else { return nil }
        let destination = image.url.deletingLastPathComponent().appendingPathComponent(newName)
        // A change of case alone is allowed; any other existing file is not overwritten.
        if FileManager.default.fileExists(atPath: destination.path), newName.lowercased() != image.name.lowercased() {
            Self.showProblem("Couldn’t rename “\(image.name)”", detail: "There’s already a file called “\(newName)” in its folder.")
            return nil
        }
        do {
            try FileManager.default.moveItem(at: image.url, to: destination)
        } catch {
            Self.showProblem("Couldn’t rename “\(image.name)”", error)
            return nil
        }
        let folder = (image.path as NSString).deletingLastPathComponent
        let renamed = VaultImage(path: folder.isEmpty ? newName : folder + "/" + newName, url: destination)
        images = images.map { $0.path == image.path ? renamed : $0 }
        NotificationCenter.default.post(name: .pointNoteMoved, object: self, userInfo: ["old": image.path, "new": renamed.path])
        if let index {
            Task {
                let ids = Set(((try? await index.linking(to: image.name)) ?? []).map(\.note))
                let showing = notes.filter { ids.contains($0.id) }
                guard !showing.isEmpty else { return }
                NotificationCenter.default.post(name: .pointSaveNow, object: self)
                Self.renameEmbeds([(image, renamed)], in: showing)
            }
        }
        return renamed
    }

    /// Moves an image to the Trash (the Finder's: no note goes with it).
    func trashImage(_ image: VaultImage) {
        trashUnusedImages([image])
    }

    /// The images no note embeds or links to, as the index knows them.
    func unusedImages() async -> [VaultImage] {
        guard let index, let linked = try? await index.linkedNames() else { return [] }
        return VaultImages.unused(images, linkedNames: linked)
    }

    /// Moves images to the Trash (the Finder's, since no note goes with them).
    func trashUnusedImages(_ unused: [VaultImage]) {
        var gone = Set<String>()
        for image in unused {
            do {
                try FileManager.default.trashItem(at: image.url, resultingItemURL: nil)
                gone.insert(image.path)
            } catch {
                PointLog.problem("couldn't move \(image.path) to the Trash: \(error.localizedDescription)")
            }
        }
        images.removeAll { gone.contains($0.path) }
        if gone.count < unused.count {
            Self.showProblem("Couldn’t move \(unused.count - gone.count) of the images to the Trash")
        }
    }

    /// The images a note shows, as they are in the vault.
    private func imagesShown(by note: Note) -> [VaultImage] {
        guard let root, let text = try? NoteReader.read(contentsOf: note.url) else { return [] }
        var found: [VaultImage] = []
        for embed in VaultImages.embeds(in: text) where !embed.isWeb {
            if let image = VaultImages.resolve(embed.target, from: note.id, images: imagesByName, root: root), !found.contains(image) {
                found.append(image)
            }
        }
        return found
    }

    /// Moves to the trash, with the note trashed as `name`, those of its images no other note
    /// shows (as the index knows them), and records them, to come back with it.
    private func trashImages(_ shown: [VaultImage], withNote note: Note, trashedAs name: String) {
        guard let root, let index, !shown.isEmpty else { return }
        Task {
            var onlyHere: [VaultImage] = []
            for image in shown {
                let others = ((try? await index.linking(to: image.name)) ?? []).filter { $0.note != note.id }
                if others.isEmpty { onlyHere.append(image) }
            }
            let trashed = VaultTrash.move(onlyHere, vault: root)
            guard !trashed.isEmpty else { return }
            let gone = Set(trashed.map(\.path))
            images.removeAll { gone.contains($0.path) }
            trashRecords[name]?.images = trashed
        }
    }

    /// Renames the images named after a note (`Meeting 1.png`) when the note is renamed (now
    /// at `url`), and their embeds in it and any other note showing them. An image whose new
    /// name is taken keeps its old one, which still works.
    private func renameImages(of note: Note, to url: URL) {
        let newName = url.deletingPathExtension().lastPathComponent
        guard newName != note.name else { return }
        var renamed: [(from: VaultImage, to: VaultImage)] = []
        for image in images {
            guard let name = VaultImages.renamed(image.name, fromNote: note.name, toNote: newName) else { continue }
            let destination = image.url.deletingLastPathComponent().appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            do {
                try FileManager.default.moveItem(at: image.url, to: destination)
            } catch {
                PointLog.problem("couldn't rename \(image.path): \(error.localizedDescription)")
                continue
            }
            let folder = (image.path as NSString).deletingLastPathComponent
            renamed.append((image, VaultImage(path: folder.isEmpty ? name : folder + "/" + name, url: destination)))
        }
        guard !renamed.isEmpty else { return }
        let moved = Dictionary(renamed.map { ($0.from.path, $0.to) }, uniquingKeysWith: { first, _ in first })
        images = images.map { moved[$0.path] ?? $0 }
        // The note itself, at its new name, now (before it's opened there), then any other the
        // index says shows them.
        let itself = Note(id: note.id, url: url, title: note.title, modified: note.modified, created: note.created, isDownloaded: true)
        Self.renameEmbeds(renamed, in: [itself])
        guard let index else { return }
        Task {
            var ids = Set<Note.ID>()
            for pair in renamed { ids.formUnion(((try? await index.linking(to: pair.from.name)) ?? []).map(\.note)) }
            ids.remove(note.id)
            let others = notes.filter { ids.contains($0.id) }
            guard !others.isEmpty else { return }
            NotificationCenter.default.post(name: .pointSaveNow, object: self)
            Self.renameEmbeds(renamed, in: others)
        }
    }

    /// Rewrites embeds of renamed images in notes, each only if unchanged meanwhile.
    private static func renameEmbeds(_ renamed: [(from: VaultImage, to: VaultImage)], in notes: [Note]) {
        let change = VaultChanges.apply("Renamed images", to: notes) { text in
            var result = text, changed = false
            for pair in renamed {
                if let rewritten = VaultImages.renamingEmbeds(of: pair.from.name, to: pair.to.name, in: result) {
                    result = rewritten
                    changed = true
                }
            }
            return changed ? result : nil
        }
        if !change.skippedNotes.isEmpty || !change.unreadNotes.isEmpty {
            PointLog.problem("couldn't update image embeds in \(change.skippedNotes + change.unreadNotes)")
        }
    }

    // MARK: Search index

    private(set) var index: SearchIndex?
    /// Goes up whenever the index changes, so windows can refresh their searches.
    @Published private(set) var indexGeneration = 0

    /// Opens (creating if needed) the search index for the vault at `url`. It lives in the
    /// app's own storage, never in the vault, named by a hash of the vault's path.
    private func openIndex(for url: URL) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Point/Index", isDirectory: true)
        index = try? SearchIndex(url: folder.appendingPathComponent("\(Self.vaultKey(url)).sqlite"))
    }

    // MARK: What search learns

    /// Which notes are opened, and which are picked for what's typed, on this Mac: search
    /// puts them first among results of similar quality (`SearchHistory.rank`).
    private(set) var searchHistory = SearchHistory() {
        didSet {
            recentCache = nil
            // Recent changes with each note opened.
            if showsRecentInSidebar { listVersion += 1; objectWillChange.send() }
        }
    }
    private var searchHistoryFile: SearchHistory.File?
    /// The note opened last, which counts once it has stayed open a moment: stepping through
    /// a list opens each note on the way, but chooses none of them.
    private var pendingOpen: (id: Note.ID, date: Date, query: String?)?
    private var pendingOpenTask: Task<Void, Never>?
    private var saveHistoryTask: Task<Void, Never>?
    /// How long a note must stay open to count as chosen.
    private static let openDwell: UInt64 = 2_000_000_000

    /// Kept next to the index, in the app's own storage, never in the vault.
    private func openSearchHistory(for url: URL) {
        pendingOpenTask?.cancel()
        pendingOpen = nil
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Point/History", isDirectory: true)
        let file = SearchHistory.File(url: folder.appendingPathComponent("\(Self.vaultKey(url)).json"))
        searchHistoryFile = file
        searchHistory = file.load()
    }

    /// A note opened on purpose (not restored at launch, nor gone back or forward to), and
    /// what had been typed to find it, if it was a search result.
    func noteOpened(_ id: Note.ID, searchedFor query: String? = nil) {
        guard Subject(pageID: id) == nil else { return } // Not a note.
        pendingOpenTask?.cancel()
        pendingOpen = (id, Date(), query.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 })
        pendingOpenTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.openDwell)
            guard !Task.isCancelled, let self, let open = self.pendingOpen else { return }
            self.pendingOpen = nil
            self.pendingOpenTask = nil
            if let query = open.query {
                self.searchHistory.picked(open.id, for: query, at: open.date)
            } else {
                self.searchHistory.opened(open.id, at: open.date)
            }
            self.saveSearchHistory()
        }
    }

    /// A search result chosen after typing `query`, from a list it isn't stepped through
    /// (the palette): counts at once, in place of the open it made.
    func resultPicked(_ id: Note.ID, for query: String) {
        if pendingOpen?.id == id {
            pendingOpenTask?.cancel()
            pendingOpenTask = nil
            pendingOpen = nil
        }
        searchHistory.picked(id, for: query)
        saveSearchHistory()
    }

    func forgetSearchHistory() {
        pendingOpenTask?.cancel()
        pendingOpen = nil
        searchHistory.forget()
        saveSearchHistory()
        commandHistory.forget()
        Self.commandHistoryFile.save(commandHistory)
    }

    /// Which palette commands are run, how often and how lately, and which was picked for
    /// what was typed, on this Mac, in any vault: the palette lists them first. Kept by a
    /// command's key (`PaletteCommand.key`), as notes are kept by path.
    private(set) lazy var commandHistory = Self.commandHistoryFile.load()
    private static let commandHistoryFile = SearchHistory.File(url: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Point/History/commands.json"))

    /// A palette command run, after typing `query` (empty if it was picked from the list).
    func commandRun(_ key: String, for query: String) {
        let query = query.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { commandHistory.opened(key) } else { commandHistory.picked(key, for: query) }
        // Small, and run seldom: saved at once.
        Self.commandHistoryFile.save(commandHistory)
    }

    /// Notes that are gone take what was learned about them with them. Not while the vault
    /// reads as empty, which is more likely a folder that's unavailable for a moment.
    private func forgetDeletedNotes() {
        guard !notes.isEmpty else { return }
        let before = searchHistory
        searchHistory.keepOnly(Set(notes.map(\.id)))
        if searchHistory != before { saveSearchHistory() }
        foldMemory?.keepOnly(Set(notes.map(\.id)))
        // Once a launch: notes deleted for good on the iPhone, or as the trash ran out.
        if versions != nil, !hasPrunedVersions { pruneVersions() }
    }

    private func saveSearchHistory() {
        saveHistoryTask?.cancel()
        saveHistoryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self, let file = self.searchHistoryFile else { return }
            file.save(self.searchHistory)
        }
    }

    /// A short, stable name for a vault, from a hash of its path.
    /// Whether a window has already opened the way the app was left, this launch: only the
    /// first window does. Later ones start fresh.
    private var hasRestoredWindow = false

    func claimWindowRestore() -> Bool {
        defer { hasRestoredWindow = true }
        return !hasRestoredWindow
    }

    static func vaultKey(_ url: URL) -> String {
        SHA256.hash(data: Data(url.resolvingSymlinksInPath().path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Brings the index up to date after a scan.
    private func updateIndex() {
        guard let index else { return }
        let notes = notes
        let generation = vaultGeneration
        Task {
            let changed: Int
            do {
                changed = try await index.update(notes: notes)
            } catch {
                // Searches go on using the index as it was; the next scan tries again.
                PointLog.problem("couldn't update the search index: \(error.localizedDescription)")
                return Trace.mark("index update failed: \(error.localizedDescription)")
            }
            let unreadable = await index.unreadableNotes
            Trace.mark("index updated: \(changed) notes changed\(unreadable.isEmpty ? "" : ", \(unreadable.count) unreadable")")
            if !unreadable.isEmpty { PointLog.problem("couldn't read \(unreadable.count) notes to index them; they'll be tried again") }
            guard generation == vaultGeneration else { return }
            if changed > 0 { indexGeneration += 1 }
            if changed > 0 || propertyValues.isEmpty, let values = try? await index.propertyValues(), generation == vaultGeneration {
                propertyValues = values
            }
            if changed > 0 || personNoteIDs == nil, generation == vaultGeneration { await loadPersonNotes() }
            if changed > 0 || !listsLoaded, let lists = try? await index.listNotes(), generation == vaultGeneration {
                let found = Set(lists)
                if found != listNoteIDs { listNoteIDs = found }
                listsLoaded = true
            }
            if changed > 0 || propertySummaries.isEmpty, let summaries = try? await index.propertySummaries(), generation == vaultGeneration {
                propertySummaries = summaries
            }
            if changed > 0 || topicsByNote.isEmpty { await refreshTopics() }
            if changed > 0 || !listLooksLoaded { await refreshListLooks() }
            if changed > 0 || daysByNote.isEmpty { await refreshDays() }
            if changed > 0 || tagTree.entries.isEmpty {
                guard let tags = try? await index.tagsByNote(), generation == vaultGeneration else { return }
                indexedTags = tags
                tagTree = TagTree(tagsByNote: Array(tags.values))
                Trace.mark("index tags ready: \(tags.count) notes")
            }
        }
    }

    // MARK: Folders, tags and pins

    /// Worked out once per change to the notes, not every time the sidebar draws.
    @Published private(set) var folderTree = FolderTree(notes: []) { didSet { refreshSpecialFolders() } }
    /// Folders and tags pinned to the top of the sidebar, in the order they were pinned.
    @Published private(set) var pins: [SidebarPlace] = []

    /// The notes listed in a place: those not in a folder (at the top level), those directly
    /// in a folder, or those with a tag (or a tag under it).
    func notes(in place: SidebarPlace) -> [Note] {
        switch place {
        case .allNotes, .folder, .tag:
            // Asked several times each time the list draws (its rows, its count, whether it's
            // empty), and a filter of every note in the vault: kept until the notes or their
            // tags change (which is all these depend on).
            if notesInCache.version != listVersion { notesInCache = (listVersion, [:]) }
            if let known = notesInCache.lists[place.key] { return known }
            let found = findNotes(in: place)
            notesInCache.lists[place.key] = found
            return found
        default:
            return findNotes(in: place)
        }
    }

    private var notesInCache: (version: Int, lists: [String: [Note]]) = (-1, [:])

    private func findNotes(in place: SidebarPlace) -> [Note] {
        switch place {
        case .allNotes: return notes.filter { !$0.id.contains("/") }
        case .everything: return notes
        case .bookmarks: return bookmarkedNotes
        case .recent: return recentNotes
        case .lists: return notes.filter { listNoteIDs.contains($0.id) }
        case .saved(let id): return savedNotes(id)
        case .inbox: return notes(in: .allNotes)
        // Every tagged note (headed by tag in the sidebar).
        case .tags:
            let tags = tagsByNote, indexed = indexedTags
            return notes.filter { !(tags[$0.id] ?? indexed[$0.id] ?? []).isEmpty }
        case .trash, .properties, .types: return []
        case .folder(let path): return notes.filter { FolderTree.folder(of: $0.id) == path }
        case .tag(let tag): return notes.filter { TagTree.tags(indexedTags[$0.id] ?? [], include: tag) }
        case .property, .propertyValue, .kind:
            // From the index, in the list's own order.
            guard let query = place.query, let ids = noteIDs(matching: query) else { return [] }
            let found = Set(ids)
            return notes.filter { found.contains($0.id) }
        }
    }

    /// The folders or tags to show above the notes in a place, in the chosen order.
    func subplaces(of place: SidebarPlace) -> [SidebarPlace] {
        switch place {
        case .allNotes: sortedFolders(folderTree.subfolders(of: "")).map(SidebarPlace.folder)
        case .everything, .bookmarks, .trash, .propertyValue, .kind, .lists, .recent, .saved, .inbox: []
        case .types: kinds.kinds.map { .kind(kinds.property, $0.name) }
        case .tags: sortedTags(tagTree.entries.filter { $0.depth == 0 }).map { .tag($0.tag) }
        case .folder(let path): sortedFolders(folderTree.subfolders(of: path)).map(SidebarPlace.folder) + savedFilters(under: path)
        case .tag(let tag): sortedTags(tagTree.children(of: tag)).map { .tag($0.tag) }
        case .properties: propertySummaries.map { .property($0.name) }
        case .property(let name): sidebarValues(of: name).map { .propertyValue(name, $0) }
        }
    }

    /// When each folder, and each tag, last had a note in it edited (counting subfolders
    /// and nested tags), for sorting by date modified. Worked out once per change.
    private var latestEdits: (folders: [String: Date], tags: [String: Date]) {
        if let cached = latestEditsCache, cached.notes == notes.count, cached.generation == indexGeneration { return cached.value }
        var folders: [String: Date] = [:], tags: [String: Date] = [:]
        for note in notes {
            var folder = FolderTree.folder(of: note.id)
            while !folder.isEmpty {
                folders[folder] = max(folders[folder] ?? .distantPast, note.modified)
                folder = FolderTree.parent(of: folder)
            }
            for tag in listTags(for: note.id) {
                var parts = tag.lowercased().split(separator: "/").map(String.init)
                while !parts.isEmpty {
                    let key = parts.joined(separator: "/")
                    tags[key] = max(tags[key] ?? .distantPast, note.modified)
                    parts.removeLast()
                }
            }
        }
        latestEditsCache = (notes.count, indexGeneration, (folders, tags))
        return (folders, tags)
    }
    private var latestEditsCache: (notes: Int, generation: Int, value: (folders: [String: Date], tags: [String: Date]))?

    func sortedFolders(_ paths: [String]) -> [String] {
        let paths = hiddenFolders.isEmpty ? paths : paths.filter { !hiddenFolders.contains($0) }
        guard tagOrder == .modified else { return paths } // Already in Finder order.
        let latest = latestEdits.folders
        return paths.sorted { (latest[$0] ?? .distantPast) > (latest[$1] ?? .distantPast) }
    }

    func sortedTags(_ entries: [TagTree.Entry]) -> [TagTree.Entry] {
        if tagOrder == .name {
            return entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        let latest = latestEdits.tags
        return entries.sorted { (latest[$0.id] ?? .distantPast) > (latest[$1.id] ?? .distantPast) }
    }

    /// Every tag in tree order (each parent followed by its children), in the chosen order.
    var sortedTagEntries: [TagTree.Entry] {
        func walk(_ entries: [TagTree.Entry]) -> [TagTree.Entry] {
            sortedTags(entries).flatMap { [$0] + walk(tagTree.children(of: $0.tag)) }
        }
        return walk(tagTree.entries.filter { $0.depth == 0 })
    }

    /// How many notes a folder or tag holds, including in its subfolders or nested tags.
    func noteCount(of place: SidebarPlace) -> Int {
        switch place {
        case .allNotes, .everything: notes.count
        case .trash: trashedNotes.count
        case .bookmarks: bookmarkedNotes.count
        case .recent: recentNotes.count
        case .lists: listNoteIDs.count
        case .saved, .inbox: findNotes(in: place).count
        case .folder(let path): folderTree.noteCounts[path] ?? 0
        case .tag(let tag): tagTree.entries.first { $0.id == tag.lowercased() }?.count ?? 0
        case .properties: propertySummaries.count
        case .property(let name): propertySummaries.first { $0.id == name.lowercased() }?.noteCount ?? 0
        case .propertyValue(let name, let value), .kind(let name, let value):
            propertyValueList(name).first { $0.value.lowercased() == value.lowercased() }?.count ?? 0
        case .types: kinds.kinds.count
        case .tags: arrangesTags ? topicTree.names.count + unplacedTopics.count : tagTree.entries.count
        }
    }

    // MARK: Properties across the vault

    /// Every property in the vault, most used first, from the index: for the properties view.
    @Published private(set) var propertySummaries: [SearchIndex.PropertySummary] = [] { didSet { listVersion += 1 } }

    /// A property's values, each once whatever its case (spelled as most notes spell it), with
    /// how many notes give it, most used first. Short values only, as for suggestions.
    func propertyValueList(_ name: String) -> [(value: String, count: Int)] {
        let key = name.lowercased()
        if let cached = valueListCache[key], cached.generation == indexGeneration { return cached.values }
        var merged: [String: (value: String, count: Int, best: Int)] = [:]
        var order: [String] = []
        for entry in propertyValues[key] ?? [] {
            let lowered = entry.value.lowercased()
            if var existing = merged[lowered] {
                if entry.count > existing.best { (existing.value, existing.best) = (entry.value, entry.count) }
                existing.count += entry.count
                merged[lowered] = existing
            } else {
                merged[lowered] = (entry.value, entry.count, entry.count)
                order.append(lowered)
            }
        }
        let values = order.compactMap { merged[$0] }.map { (value: $0.value, count: $0.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.value.localizedStandardCompare($1.value) == .orderedAscending }
        valueListCache[key] = (indexGeneration, values)
        return values
    }
    private var valueListCache: [String: (generation: Int, values: [(value: String, count: Int)])] = [:]

    /// A title ready to look for typed words in, kept: thousands are asked for at each letter.
    func foldedTitle(_ title: String) -> FilterText.FoldedTitle {
        if let known = foldedTitles[title] { return known }
        let folded = FilterText.FoldedTitle(title)
        foldedTitles[title] = folded
        return folded
    }
    private var foldedTitles: [String: FilterText.FoldedTitle] = [:]

    // MARK: Queries

    /// What each query asked of the index last found, and as of which change to it.
    private var queryResults: [NoteQuery: (generation: Int, ids: [Note.ID])] = [:]
    private var runningQueries: Set<NoteQuery> = []

    /// The notes a query finds, in its order, from the index: what it last found at once (nil
    /// the first time), and asked again in the background if the index has changed since, the
    /// list updating when the answer comes. Never waits on the index on the main thread.
    func noteIDs(matching query: NoteQuery) -> [Note.ID]? {
        let cached = queryResults[query]
        if cached?.generation != indexGeneration, let index, runningQueries.insert(query).inserted {
            let generation = indexGeneration, vault = vaultGeneration
            Task {
                let ids = try? await index.notes(matching: query)
                runningQueries.remove(query)
                guard vault == vaultGeneration, let ids else { return }
                let before = queryResults[query]?.ids
                let changed = before != ids
                queryResults[query] = (generation, ids)
                // An embedded list needs more or less room.
                if let rows = embeddedQueries[query], before.map({ min($0.count, rows + 1) }) != min(ids.count, rows + 1) {
                    embedsChanged()
                }
                if changed {
                    // Not `listVersion`: an answer changes which notes a query finds, not the
                    // notes, so what's kept for them (each folder's notes, their rows' heights)
                    // stands.
                    queryVersion += 1
                    objectWillChange.send()
                }
            }
        }
        return cached?.ids
    }

    // MARK: Recall

    /// What came before a note (its earlier meetings with the same people, or the notes on a
    /// post's topics): people are in the properties of Point's person kind, else in `people`.
    func recall(of frontmatter: Frontmatter?, name: String) -> Recall? {
        let personKeys = pointTypes.properties.filter { $0.value.type == .person }.map(\.key)
        return Recall(frontmatter: frontmatter, name: name, typeProperty: kinds.property,
                      personProperties: personKeys.isEmpty ? ["people"] : personKeys.sorted())
    }

    /// Which earlier note is last time for a note (see `RecallLastTime`).
    func lastTime(of frontmatter: Frontmatter?, name: String) -> RecallLastTime? {
        let personKeys = pointTypes.properties.filter { $0.value.type == .person }.map(\.key)
        return RecallLastTime(frontmatter: frontmatter, name: name, typeProperty: kinds.property,
                              personProperties: personKeys.isEmpty ? ["people"] : personKeys.sorted())
    }

    /// The first line of each of some notes' text, read off the main thread.
    func firstLines(of ids: [Note.ID]) async -> [Note.ID: String] {
        let urls = ids.compactMap { id in notesByID[id].map { (id, $0.url) } }
        return await Task.detached(priority: .userInitiated) {
            var lines: [Note.ID: String] = [:]
            for (id, url) in urls {
                if let text = try? NoteReader.read(contentsOf: url), let line = PlainText.firstLine(of: text) { lines[id] = line }
            }
            return lines
        }.value
    }

    // MARK: Lists

    /// What each note read as a list is (nil: not one), as of its file's date.
    private var listsRead: [Note.ID: (modified: Date, list: ListDefinition?)] = [:]
    private var readingLists: Set<Note.ID> = []
    /// The queries of lists embedded in notes, or written in them, with the most rows any of
    /// them shows: when what they find changes that, notes restyle, so the room made for them
    /// fits.
    private var embeddedQueries: [NoteQuery: Int] = [:]

    /// The list a note is, if it is one: what was last read at once, and read again off the
    /// main thread if the note has changed since, notes restyling when that changes it.
    func listDefinition(of id: Note.ID) -> ListDefinition? {
        guard let note = notesByID[id] else { return nil }
        let read = listsRead[id]
        if read?.modified != note.modified, readingLists.insert(id).inserted {
            let url = note.url, modified = note.modified, generation = vaultGeneration
            Task {
                let list = await Task.detached(priority: .userInitiated) {
                    (try? NoteReader.read(contentsOf: url)).flatMap { ListDefinition(frontmatter: Frontmatter.parse($0)) }
                }.value
                readingLists.remove(id)
                guard generation == vaultGeneration else { return }
                let changed = listsRead[id]?.list != list || listsRead[id] == nil
                listsRead[id] = (modified, list)
                if changed, list != nil { embedsChanged() }
            }
        }
        return read?.list
    }

    /// How tall the block drawn for `![[target]]` in a note is, if the target is a list: nil
    /// until it's known to be one and what it finds is known.
    func listEmbedHeight(_ target: String, from sourceID: Note.ID) -> CGFloat? {
        guard let note = linkResolver.resolve(wikiTarget: target, from: sourceID), note.id != sourceID,
              let list = listDefinition(of: note.id) else { return nil }
        embeddedQueries[list.query] = max(embeddedQueries[list.query] ?? 0, ListEmbed.rows)
        guard let ids = noteIDs(matching: list.query) else { return nil }
        return ListEmbed.height(count: ids.count, hasColumns: !list.columns.isEmpty)
    }

    /// How tall the block drawn for a `list` block in a note is, showing `rows` of what it
    /// finds under its filters, `filters` tall, and how many it finds (nil until that's known):
    /// nil if the block doesn't read as a list, so it shows as code. Until what it finds is
    /// known, the room for `lastCount`, what the block found before it changed, or for none,
    /// so its lines don't show for a moment first.
    func listBlockHeight(_ body: String, rows: Int, filters: CGFloat, lastCount: Int?) -> (height: CGFloat, count: Int?)? {
        guard let list = ListDefinition(block: body) else { return nil }
        embeddedQueries[list.query] = max(embeddedQueries[list.query] ?? 0, rows)
        let count = noteIDs(matching: list.query)?.count
        return (ListBlockEmbed.height(count: count ?? lastCount ?? 0, rows: rows, filters: filters), count)
    }

    /// The note an embed names, if it's a list.
    func embeddedListID(_ target: String, from sourceID: Note.ID) -> Note.ID? {
        linkResolver.resolve(wikiTarget: target, from: sourceID)?.id
    }

    /// Some properties' values for some notes, from the index, for a list's columns: by note,
    /// then by property name in lowercase. Empty if there's no index.
    func propertyValues(_ names: [String], of ids: [Note.ID]) async -> [Note.ID: [String: [String]]] {
        guard let index, !names.isEmpty, !ids.isEmpty else { return [:] }
        return (try? await index.propertyValues(names, of: ids)) ?? [:]
    }

    /// The properties the notes a query finds use, most used among them first, from the
    /// index: for a list's sort and columns menus. Empty if there's no index.
    func propertyNames(matching query: NoteQuery) async -> [String] {
        guard let index else { return [] }
        return ((try? await index.propertyNames(matching: query)) ?? []).map(\.name)
    }

    func isPinned(_ place: SidebarPlace) -> Bool { pins.contains(place) }

    // MARK: Property types

    /// The vault's property types, shared with Obsidian (`.obsidian/types.json`).
    @Published private(set) var propertyTypes = PropertyTypes()

    func setPropertyType(_ type: PropertyType, forKey key: String) {
        guard propertyTypes.type(forKey: key) != type, let root else { return }
        propertyTypes.set(type, forKey: key)
        save(propertyTypes, in: root)
    }

    /// A property renamed in a note: its type goes with the new name, for that name.
    func renamePropertyType(_ key: String, to newKey: String) {
        guard let root else { return }
        let before = propertyTypes
        propertyTypes.rename(key, to: newKey)
        if propertyTypes != before { save(propertyTypes, in: root) }
        let pointBefore = pointTypes
        pointTypes.rename(key, to: newKey)
        if pointTypes != pointBefore { try? pointTypes.save(vault: root) }
    }

    // MARK: Kinds of note

    /// What notes can be (`.point/kinds.json`): offered for new notes, and as `type`'s choices.
    @Published private(set) var kinds = NoteKinds()

    /// Reads the kinds again, and offers them as `type`'s choices.
    func loadKinds() {
        guard let root else { return }
        let loaded = NoteKinds.load(vault: root)
        if loaded != kinds {
            let personKindChanged = loaded.personKind != kinds.personKind
            let looksChanged = loaded.listLookProperties != kinds.listLookProperties || loaded.kinds != kinds.kinds
            kinds = loaded
            if personKindChanged { Task { await loadPersonNotes() } }
            if looksChanged { Task { await refreshListLooks() } }
        }
        let implied = kinds.choice.map { [kinds.property: $0] } ?? [:]
        if pointTypes.implied != implied { pointTypes.implied = implied }
        Task { await loadKindProperties() }
    }

    /// Each kind's properties in its first template's order, by its name in lowercase: what a
    /// note's chips follow. Read in the background, as the templates can be many.
    @Published private(set) var kindProperties: [String: [String]] = [:]

    private func loadKindProperties() async {
        guard let root else { return }
        let kinds = kinds, settings = settings
        let found = await Task.detached(priority: .userInitiated) { () -> [String: [String]] in
            let available = Templates.available(in: root, settings: settings)
            var found: [String: [String]] = [:]
            for kind in kinds.kinds {
                guard let first = NoteKinds.templates(of: kind, among: available).first,
                      let text = try? String(contentsOf: first.url, encoding: .utf8) else { continue }
                found[kind.name.lowercased()] = Frontmatter.parse(text)?.properties.map(\.key) ?? []
            }
            return found
        }.value
        guard root == self.root, kinds == self.kinds else { return }
        if found != kindProperties { kindProperties = found }
        changeFolding { $0.setStarts(kinds, templates: found) }
    }

    /// Whether each type's properties start as a card under the title, or folded into a line.
    /// Kept on this Mac for each vault, with how each type starts, so the first note shown
    /// doesn't change as the templates are read.
    @Published private(set) var propertyFolding = PropertyFolding()

    private static func foldingKey(_ root: URL) -> String { "propertyFolding." + vaultKey(root) }

    private func loadFolding(for root: URL) {
        propertyFolding = UserDefaults.standard.data(forKey: Self.foldingKey(root)).flatMap { try? JSONDecoder().decode(PropertyFolding.self, from: $0) } ?? PropertyFolding()
    }

    private func changeFolding(_ change: (inout PropertyFolding) -> Void) {
        var new = propertyFolding
        change(&new)
        guard let root, new != propertyFolding else { return }
        propertyFolding = new
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: Self.foldingKey(root))
    }

    /// What type a note says it is, as it's written.
    func noteType(of frontmatter: Frontmatter?) -> String {
        frontmatter?.properties.first { isNoteTypeProperty($0.key) }?.values.first ?? ""
    }

    func opensProperties(of frontmatter: Frontmatter?) -> Bool { propertyFolding.isOpen(noteType(of: frontmatter)) }

    /// Unfolds the properties of every note of this one's type, or folds them, from now on.
    func setOpensProperties(_ isOpen: Bool, of frontmatter: Frontmatter?) {
        changeFolding { $0.choose(isOpen, for: noteType(of: frontmatter)) }
    }

    /// The properties of a note's kind in order, and those to ask for when it lacks them: its
    /// date, and the lists, choices and people (topics, a status), not the free text.
    func expectedProperties(of frontmatter: Frontmatter) -> (order: [String], prompts: [String]) {
        let type = frontmatter.properties.first { isNoteTypeProperty($0.key) }?.values.first ?? ""
        guard let order = kindProperties[type.trimmingCharacters(in: .whitespaces).lowercased()] else { return ([kinds.property, "date"], []) }
        let prompts = order.filter { key in
            if isNoteTypeProperty(key) { return false }
            let type = propertyTypes.type(forKey: key) ?? PropertyType.suggested(forKey: key)
            return ["date", "status"].contains(key.lowercased()) || type == .list || type == .tags || pointTypes.definition(forKey: key) != nil
        }
        return (order, prompts)
    }

    /// How notes look in note lists, by their kinds (`detail` and `read` in the kinds file):
    /// only notes that look different are here. From the index, after each change to it.
    @Published private(set) var listLooks: [Note.ID: NoteKinds.ListLook] = [:] {
        didSet {
            tracksReading = listLooks.values.contains { $0.readProperty != nil }
            listVersion += 1
        }
    }
    private var listLooksLoaded = false

    func refreshListLooks() async {
        let kinds = kinds, generation = vaultGeneration
        let names = kinds.listLookProperties
        guard let index else { return }
        guard !names.isEmpty else {
            if !listLooks.isEmpty { listLooks = [:] }
            listLooksLoaded = true
            return
        }
        guard let values = try? await index.propertyValues(named: names), generation == vaultGeneration, kinds == self.kinds else { return }
        let templates = settings.templatesFolder
        let looks = await Task.detached(priority: .utility) {
            NoteKinds.withoutReading(values.compactMapValues { kinds.listLook(values: $0) }, inFolder: templates)
        }.value
        guard generation == vaultGeneration, kinds == self.kinds else { return }
        listLooksLoaded = true
        if looks != listLooks { listLooks = looks }
        Trace.mark("list looks ready: \(looks.count) notes")
    }

    /// Whether any note says when it was read: if none does, no list offers only the unread.
    private(set) var tracksReading = false

    /// Whether a note can be marked read or unread: its kind has a `read` property.
    func canMarkRead(_ id: Note.ID) -> Bool { listLooks[id]?.readProperty != nil }

    func isUnread(_ id: Note.ID) -> Bool { listLooks[id]?.isUnread == true }

    /// Marks a note read (its kind's `read` property set to today) or unread (emptied). Any
    /// editor of it saves first, and takes the change at once; the note keeps its date edited,
    /// so a list in that order doesn't move. Its row shows it before the index catches up.
    func setRead(_ id: Note.ID, _ read: Bool) {
        guard let note = notesByID[id], var look = listLooks[id], let property = look.readProperty else { return }
        let verb = read ? "read" : "unread"
        guard EditorSession.save(note.url) else {
            return Self.showProblem("Couldn’t mark “\(note.title)” \(verb)", detail: "Point couldn’t save the note first.")
        }
        do {
            let text = try NoteReader.read(contentsOf: note.url)
            let marked = read ? NoteKinds.markingRead(text, property: property, on: NoteKinds.day())
                              : NoteKinds.markingUnread(text, property: property)
            if marked != text {
                switch try NoteWriter.write(marked, to: note.url, expecting: text, ifChanged: .report, keepingDate: true) {
                case .saved: break
                default:
                    return Self.showProblem("Couldn’t mark “\(note.title)” \(verb)",
                                            detail: "The note changed while Point was marking it. Try again.")
                }
            }
        } catch {
            return Self.showProblem("Couldn’t mark “\(note.title)” \(verb)", error)
        }
        look.isUnread = !read
        listLooks[id] = look
        filesChanged([note.url])
    }

    /// A filled-in template applied to a note that isn't open in an editor, in its file.
    func applyTemplate(_ rendered: String, toClosed note: Note) {
        guard EditorSession.save(note.url) else {
            return Self.showProblem("Couldn’t apply the template to “\(note.title)”", detail: "Point couldn’t save the note first.")
        }
        do {
            let text = try NoteReader.read(contentsOf: note.url)
            let applied = Templates.applied(rendered, to: text)
            guard applied != text else { return }
            switch try NoteWriter.write(applied, to: note.url, expecting: text, ifChanged: .report) {
            case .saved: break
            default:
                return Self.showProblem("Couldn’t apply the template to “\(note.title)”",
                                        detail: "The note changed while Point was writing it. Try again.")
            }
        } catch {
            return Self.showProblem("Couldn’t apply the template to “\(note.title)”", error)
        }
        filesChanged([note.url])
    }

    /// A kind's templates in the templates folder, each with a short label.
    func templates(of kind: NoteKinds.Kind) -> [(label: String, url: URL)] {
        NoteKinds.templates(of: kind, among: templates)
    }

    // MARK: Point's own types, and people

    /// Point's own kinds of property (choice, person, rating, link to note), from the
    /// vault's `.point/types.json`.
    @Published private(set) var pointTypes = PointTypes()

    /// Gives a property one of Point's own kinds (nil: back to Obsidian's types alone). It's
    /// kept in Obsidian's types too, as the type it's written as, for editing alongside.
    func setPointType(_ definition: PointTypes.Definition?, forKey key: String) {
        guard let root, pointTypes.definition(forKey: key) != definition else { return }
        pointTypes.set(definition, forKey: key)
        do { try pointTypes.save(vault: root) } catch {
            Self.showProblem("Couldn’t save the property’s type", error)
        }
        if let definition, propertyTypes.type(forKey: key) != definition.type.baseType {
            propertyTypes.set(definition.type.baseType, forKey: key)
            save(propertyTypes, in: root)
        }
        listVersion += 1
    }

    /// The notes that are lists, marked as such in note lists and gathered under Lists.
    @Published private(set) var listNoteIDs: Set<Note.ID> = [] { didSet { listVersion += 1 } }
    private var listsLoaded = false

    /// The notes of the person kind (`type: Person`), if the vault has one.
    private var personNoteIDs: [Note.ID]? { didSet { peopleCache = nil } }

    func loadPersonNotes() async {
        guard let index, let kind = kinds.personKind else { personNoteIDs = []; return }
        personNoteIDs = (try? await index.notes(matching: NoteQuery([.property(kinds.property, .equals(kind.name))]))) ?? []
    }

    /// People's names cut short, for a note's chips, as clear as they can be among everyone
    /// the vault names.
    var shortNames: ShortNames {
        if let cached = shortNamesCache, cached.version == listVersion { return cached.names }
        let linked = (propertyValues["people"] ?? []).map { NoteKinds.shownValue($0.value) }
        let names = ShortNames(people: people + linked)
        shortNamesCache = (listVersion, names)
        return names
    }
    private var shortNamesCache: (version: Int, names: ShortNames)?

    /// People, by their notes' titles: notes of the person kind, notes in the people folder,
    /// and whoever's linked in a property of the person kind, most linked first.
    var people: [String] {
        if let cached = peopleCache, cached.version == listVersion { return cached.names }
        var counts: [String: (name: String, count: Int)] = [:]
        for id in personNoteIDs ?? [] {
            if let note = notesByID[id] { counts[note.title.lowercased()] = (note.title, 0) }
        }
        if let folder = pointTypes.peopleFolder(among: folderTree.subfolders(of: "")) {
            for note in notes where FolderTree.folder(of: note.id) == folder || note.id.hasPrefix(folder + "/") {
                counts[note.title.lowercased()] = (note.title, 0)
            }
        }
        let personKeys = pointTypes.properties.filter { $0.value.type == .person }.map { $0.key.lowercased() }
        for key in personKeys {
            for entry in propertyValues[key] ?? [] {
                guard let name = PropertyLink.linkedName(entry.value) else { continue }
                let existing = counts[name.lowercased()]
                counts[name.lowercased()] = (existing?.name ?? name, (existing?.count ?? 0) + entry.count)
            }
        }
        let names = counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.name)
        peopleCache = (listVersion, names)
        return names
    }
    private var peopleCache: (version: Int, names: [String])?

    /// People whose names have a word starting with what's typed (all of them, with nothing
    /// typed), most linked first.
    func peopleSuggestions(for typed: String, excluding: [String] = [], limit: Int = 8) -> [String] {
        let query = typed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]@ "))
        let taken = Set(excluding.compactMap { PropertyLink.linkedName($0)?.lowercased() ?? $0.lowercased() })
        return Array(people.filter { name in
            !taken.contains(name.lowercased())
                && (query.isEmpty || name.lowercased().split(separator: " ").contains { $0.hasPrefix(query) } || name.lowercased().hasPrefix(query))
        }.prefix(limit))
    }

    /// Notes to link to from a property of the link-to-note kind: those in its folder (any,
    /// if none) whose titles fit what's typed.
    func noteSuggestions(inFolder folder: String?, typed: String, limit: Int = 8) -> [String] {
        let query = typed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        return Array(notes.lazy.filter { note in
            (folder == nil || FolderTree.folder(of: note.id) == folder || note.id.hasPrefix(folder! + "/"))
                && (query.isEmpty || note.title.lowercased().contains(query))
        }.map(\.title).prefix(limit))
    }

    private func save(_ types: PropertyTypes, in root: URL) {
        do { try types.save(vault: root) } catch {
            Self.showProblem("Couldn’t save the property’s type", error)
        }
    }

    /// Tags in the vault starting with (or containing) what's typed, for completing a tag.
    /// The values each property is given across the vault (by its name, lowercased), most
    /// used first, from the index.
    private(set) var propertyValues: [String: [(value: String, count: Int)]] = [:] { didSet { valueListCache = [:]; listVersion += 1 } }

    /// Values given to the property `key` in other notes that fit what's typed, most used
    /// first: a field suggests what's been put in it before ("[[Ann]]" in people, "Design"
    /// in topics). Matched on the words shown, without a link's brackets.
    func propertySuggestions(forKey key: String, typed: String, excluding: [String] = []) -> [String] {
        let query = typed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        guard !query.isEmpty else { return [] }
        let taken = Set(excluding.map { $0.lowercased() })
        func shown(_ value: String) -> String {
            value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        }
        let values = (propertyValues[key.lowercased()] ?? []).filter { !taken.contains($0.value.lowercased()) }
        let starting = values.filter { shown($0.value).hasPrefix(query) }
        let wordStarting = values.filter { !shown($0.value).hasPrefix(query) && shown($0.value).split(separator: " ").contains { $0.hasPrefix(query) } }
        // The same name written as a link and as plain text is one suggestion, as most used.
        var seen = Set<String>()
        return Array((starting + wordStarting).map(\.value).filter { seen.insert(shown($0)).inserted }.prefix(6))
    }

    func tagSuggestions(for partial: String, excluding: [String] = []) -> [String] {
        let typed = partial.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard !typed.isEmpty else { return [] }
        let taken = Set(excluding.map { $0.lowercased() })
        let tags = tagTree.entries.map(\.tag).filter { !taken.contains($0.lowercased()) }
        let starting = tags.filter { $0.lowercased().hasPrefix(typed) }
        let containing = tags.filter { !$0.lowercased().hasPrefix(typed) && $0.lowercased().contains(typed) }
        return Array((starting.sorted() + containing.sorted()).prefix(6))
    }

    /// Notes bookmarked, in their order: Obsidian's bookmarks (`.obsidian/bookmarks.json`), so
    /// the iPhone (and Obsidian) have the same ones. Kept by path, so a bookmark to a note moved
    /// outside Point (or deleted) is simply not listed.
    @Published private(set) var bookmarks: [Note.ID] = []

    /// The bookmarked notes that exist.
    var bookmarkedNotes: [Note] {
        bookmarks.compactMap { notesByID[$0] }
    }

    func isBookmarked(_ id: Note.ID) -> Bool { bookmarks.contains(id) }

    func toggleBookmark(_ id: Note.ID) {
        guard let root else { return }
        do {
            if isBookmarked(id) {
                try ObsidianBookmarks.remove(id, vault: root)
            } else {
                try ObsidianBookmarks.add(id, vault: root)
            }
        } catch {
            Self.showProblem("Couldn’t change the bookmark", error)
        }
        loadBookmarks()
    }

    /// Reads the vault's bookmarks again (a cheap read of one small file).
    private func loadBookmarks() {
        guard let root else { return }
        let loaded = ObsidianBookmarks.load(vault: root).map(\.path)
        if loaded != bookmarks { bookmarks = loaded }
    }

    /// Bookmarks Point kept on this Mac alone (before 10 November 2026), added to the vault's
    /// once, after any already there, then forgotten here.
    private func moveBookmarksIntoVault(_ root: URL) {
        let key = "bookmarks." + Self.vaultKey(root)
        guard let kept = UserDefaults.standard.stringArray(forKey: key) else { return }
        do {
            for id in kept { try ObsidianBookmarks.add(id, vault: root) }
            UserDefaults.standard.removeObject(forKey: key)
        } catch {
            PointLog.problem("couldn't move this Mac's bookmarks into the vault: \(error.localizedDescription)")
        }
    }

    // MARK: Saved filters, and how folders look

    /// The vault's saved filters, and its folders' icons (`.point/sidebar.json`).
    @Published private(set) var sidebar = SidebarSettings() { didSet { listVersion += 1 } }

    /// Reads them again (another device may have changed them). False, keeping those read
    /// before, if the file can't be read: then nothing writes over it.
    @discardableResult
    func loadSidebar() -> Bool {
        guard let root else { return false }
        let url = root.appendingPathComponent(SidebarSettings.path)
        var loaded = SidebarSettings()
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                loaded = try SidebarSettings(json: Data(contentsOf: url))
            } catch {
                PointLog.problem("couldn't read the sidebar's settings: \(error.localizedDescription)")
                return false
            }
        }
        if loaded != sidebar { sidebar = loaded }
        return true
    }

    /// Changes them, as last saved, and saves them, if that changed anything. Says whether
    /// they're as asked now.
    @discardableResult
    func changeSidebar(_ problem: String, _ change: (inout SidebarSettings) -> Void) -> Bool {
        guard let root else { return false }
        guard loadSidebar() else {
            Self.showProblem(problem, detail: "Point couldn’t read \(SidebarSettings.path), so it left it as it is.")
            return false
        }
        var changed = sidebar
        change(&changed)
        guard changed != sidebar else { return true }
        do {
            let url = root.appendingPathComponent(SidebarSettings.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try changed.json().write(to: url, options: .atomic)
            sidebar = changed
            return true
        } catch {
            Self.showProblem(problem, error)
            return false
        }
    }

    // MARK: Tags

    /// Which tags are part of which (`.point/tags.json`).
    @Published private(set) var topicTree = TopicTree() { didSet { listVersion += 1; topicCountsCache = nil } }
    /// The tags in each note's properties, which say what it's about (`indexedTags` has those in
    /// its text too, which only mention): from the index, after each change to it.
    @Published private(set) var topicsByNote: [Note.ID: [String]] = [:] {
        didSet {
            listVersion += 1
            topicCountsCache = nil
            topicNames = [:]
            for topic in topicsByNote.values.joined() where topicNames[topic.lowercased()] == nil { topicNames[topic.lowercased()] = topic }
        }
    }
    /// The topics notes are on, by their names in lower case, as one of the notes spells each.
    private(set) var topicNames: [String: String] = [:]
    private var topicCountsCache: [String: Int]?

    /// How many notes are on each topic (in lower case), or on anything nested in it.
    var topicCounts: [String: Int] {
        if let topicCountsCache { return topicCountsCache }
        let counts = topicTree.counts(ofNotes: topicsByNote.values)
        topicCountsCache = counts
        return counts
    }

    /// What's listed below a person's own text.
    struct SubjectNotes {
        struct Group: Identifiable {
            let title: String
            var notes: [Note]
            var id: String { title.lowercased() }
        }
        /// Each note once, under the first of these it's in.
        var groups: [Group]
        var count: Int { groups.reduce(0) { $0 + $1.notes.count } }
    }

    /// The notes with a person, by them, and that mention them, newest first; as last worked out
    /// while nothing's changed.
    func notes(of subject: Subject) -> SubjectNotes {
        guard case .person(let name) = subject else { return SubjectNotes(groups: []) }
        let mentioning = noteIDs(matching: NoteQuery([.linksTo(name)], sort: []))
        if subjectNotes.version != listVersion || subjectNotes.queries != queryVersion { subjectNotes = (listVersion, queryVersion, [:]) }
        if let known = subjectNotes.of[subject.pageID] { return known }
        let own = pageNote(of: subject)?.id, key = name.lowercased()
        var groups: [SubjectNotes.Group] = [.init(title: "With \(name)", notes: []), .init(title: "By \(name)", notes: []), .init(title: "Mentioned in", notes: [])]
        var seen: Set<Note.ID> = own.map { [$0] } ?? []
        for (at, all) in [peopleByNote, authorsByNote].enumerated() {
            for (id, names) in all where names.contains(where: { $0.lowercased() == key }) && seen.insert(id).inserted { if let note = notesByID[id] { groups[at].notes.append(note) } }
        }
        groups[2].notes = (mentioning ?? []).filter { seen.insert($0).inserted }.compactMap { notesByID[$0] }
        for at in groups.indices { sortNewest(&groups[at].notes) }
        let found = SubjectNotes(groups: groups.filter { !$0.notes.isEmpty })
        subjectNotes.of[subject.pageID] = found
        return found
    }

    private func sortNewest(_ notes: inout [Note]) { notes.sort { sort == .created ? $0.created > $1.created : $0.modified > $1.modified } }

    /// The notes on a tag's page, newest first; as last worked out while nothing's changed.
    func notes(taggedWith tag: String) -> TagNotes {
        if tagNotes.version != listVersion { tagNotes = (listVersion, [:]) }
        let key = tag.lowercased()
        if let known = tagNotes.of[key] { return known }
        let started = Date()
        defer { Trace.mark("notes of #\(tag) in \(String(format: "%.1f", Date().timeIntervalSince(started) * 1000)) ms") }
        var found = TagNotes(tag: tag, tree: topicTree, named: notesNamed(as: tag), inProperties: topicsByNote, all: indexedTags) { notesByID[$0] }
        sortNewest(&found.about)
        sortNewest(&found.mentioning)
        tagNotes.of[key] = found
        return found
    }

    private var tagNotes: (version: Int, of: [String: TagNotes]) = (-1, [:])

    private func notesNamed(as tag: String) -> [Note] {
        TagNotes.named(as: tag, tree: topicTree, among: notesByTagName, templatesFolder: settings.templatesFolder) { pages?.projects.contains($0) == true }
            .compactMap { notesByID[$0] }
    }

    private var notesByTagName: [String: [Note.ID]] {
        if let known = tagNamesCache, known.version == listVersion { return known.names }
        let names = TagNotes.titles(of: notes)
        tagNamesCache = (listVersion, names)
        return names
    }
    private var tagNamesCache: (version: Int, names: [String: [Note.ID]])?

    private var subjectNotes: (version: Int, queries: Int, of: [String: SubjectNotes]) = (-1, -1, [:])

    // MARK: People

    /// Who each note says took part, and who wrote it.
    private(set) var peopleByNote: [Note.ID: [String]] = [:]
    private(set) var authorsByNote: [Note.ID: [String]] = [:]
    /// Everyone named in either, or with a note of their own, by their name in lower case, as a note spells it.
    private(set) var personNames: [String: String] = [:]
    /// The same people in order, with what's plainly not a person's name apart.
    private(set) var peopleIndex = PeopleIndex()
    /// Each note's type, as a table shows it.
    private(set) var typesByNote: [Note.ID: String] = [:]
    /// How many notes are with or by each (in lower case).
    private(set) var personCounts: [String: Int] = [:]
    /// A note's other names, each with all of them and the note's own: a person linked
    /// by one is the same as by another.
    private(set) var otherNames: [String: [String]] = [:]

    /// The notes that can be a person's page, by their names in lower case; nil
    /// until they've been read.
    private var pages: Pages?

    /// Everyone notes say took part, or with a note of their own, with the other names they go
    /// by: who a title might name. Not those who only wrote something.
    var peopleMet: [(name: String, others: [String])] {
        if let known = peopleMetCache, known.version == listVersion { return known.people }
        var names: [String: String] = [:]
        for name in peopleByNote.values.joined() where names[name.lowercased()] == nil { names[name.lowercased()] = name }
        for name in pages?.written ?? [] { names[name.lowercased()] = name }
        // One linked by another of their names is the same person as by their own.
        var met: [String: (name: String, others: [String])] = [:]
        for (key, name) in names {
            guard let all = otherNames[key], let own = all.first else { met[key] = (name, []); continue }
            met[own.lowercased()] = (own, Array(all.dropFirst()))
        }
        let people = met.values.sorted { $0.name < $1.name }
        peopleMetCache = (listVersion, people)
        return people
    }
    private var peopleMetCache: (version: Int, people: [(name: String, others: [String])])?

    /// Whether the notes' tags have been read, since the vault was opened.
    var knowsTags: Bool { pages != nil }

    private struct Pages: Equatable, Sendable {
        var people: [String: Note.ID] = [:]
        /// The projects' notes.
        var projects: Set<Note.ID> = []
        /// The people with a note that says it's a person's, named in other notes or not.
        var written: [String] = []
    }


    /// The note that's a person's page: by its own name, or by another it gives itself
    /// (`aliases`). Only a person, or a note that doesn't say what it is, is a person's. A tag's
    /// page is no note: Point makes it (see `TagPage`).
    func pageNote(of subject: Subject) -> Note? {
        guard case .person(let name) = subject else { return nil }
        let names = [name] + (otherNames[name.lowercased()] ?? [])
        guard let pages else { return names.lazy.compactMap { self.linkResolver.resolve(wikiTarget: $0, from: "") }.first }
        return names.lazy.compactMap { pages.people[$0.lowercased()].flatMap { self.notesByID[$0] } }.first
    }

    // MARK: Notes not written yet

    /// People's pages with no note: shown as the note there'd be, whose file is made once
    /// there's something to save in it.
    private var unwritten: [String: Note] = [:]

    /// The note a person's page is: theirs, or the one there'd be.
    func pageNote(_ id: Note.ID?) -> Note? {
        guard let id, let subject = Subject(pageID: id), !subject.isTag, let root else { return nil }
        if let note = pageNote(of: subject) { return note }
        if let known = unwritten[id] { return known }
        let title = NoteFiles.sanitizedTitle(subject.name)
        guard !title.isEmpty else { return nil }
        let path = (peopleFolder.isEmpty ? "" : peopleFolder + "/") + title + ".md"
        // (There's a note there that doesn't say it's a person's: it's that one.)
        if let note = notesByID[path] { return note }
        let note = Note(id: path, url: root.appendingPathComponent(path), title: title, modified: Date(), created: Date(), isDownloaded: true)
        unwritten[id] = note
        return note
    }

    /// Where a person's note goes: where the vault keeps that type.
    private var peopleFolder: String { kinds.kind(named: "Person")?.folder ?? "People" }

    /// The page of a note that isn't written yet.
    func unwrittenPage(of id: Note.ID) -> Note.ID? {
        notesByID[id] == nil ? unwritten.first { $0.value.id == id }?.key : nil
    }

    /// What a note not written yet starts with; nil for one that is.
    func unwrittenText(_ id: Note.ID) -> String? {
        guard let page = unwrittenPage(of: id), let subject = Subject(pageID: page) else { return nil }
        let day = Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        return "---\n\(kinds.property): \(subject.kind)\ncreated: \(day)\nupdated: \(day)\n---\n"
    }

    /// Its file's been made: it's a note like any other, in the tabs that showed its page.
    func wrote(_ note: Note) {
        guard let page = unwrittenPage(of: note.id) else { return }
        unwritten[page] = nil
        if let subject = Subject(pageID: page) { pages?.people[subject.name.lowercased()] = note.id }
        add(note)
        NotificationCenter.default.post(name: .pointNoteMoved, object: self, userInfo: ["old": page, "new": note.id])
    }

    private func refreshTopics() async {
        let generation = vaultGeneration
        let type = kinds.property.lowercased()
        let wanted = [TopicTree.property, "people", "author", "authors", "aliases", type]
        let all = notes.map(\.id)
        guard let index, let values = try? await index.propertyValues(named: wanted) else { return }
        typealias Names = [Note.ID: [String]]
        let found = await Task.detached(priority: .utility) { () -> (topics: Names, people: Names, authors: Names, other: [String: [String]], types: [Note.ID: String]) in
            // Another name for a note stands for the note's own, unless that's a note's too.
            var other: [String: [String]] = [:]
            let own = Set(values.keys.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() })
            for (id, properties) in values {
                guard let aliases = properties["aliases"]?.filter({ !$0.isEmpty && !own.contains($0.lowercased()) }), !aliases.isEmpty else { continue }
                let all = [((id as NSString).lastPathComponent as NSString).deletingPathExtension] + aliases
                for name in all where other[name.lowercased()] == nil { other[name.lowercased()] = all }
            }
            func names(_ keys: [String]) -> Names {
                values.compactMapValues { properties in
                    let names = keys.flatMap { properties[$0] ?? [] }.map(TopicTree.name(in:)).filter { !$0.isEmpty }
                    return names.isEmpty ? nil : names
                }
            }
            return (names([TopicTree.property]), names(["people"]), names(["author", "authors"]), other,
                    values.compactMapValues { $0[type]?.first { !$0.isEmpty }.map(NoteKinds.shownValue) })
        }.value
        let surnames = peopleIndex.surnames
        let (pages, names, counts, people) = await Task.detached(priority: .utility) { () -> (Pages, [String: String], [String: Int], PeopleIndex) in
            var pages = Pages()
            // (Of two with one name, one that says what it is, then the shorter path, as links go.)
            for id in all.sorted(by: { $0.count != $1.count ? $0.count < $1.count : $0 < $1 }) {
                let name = ((id as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
                switch values[id]?[type]?.first(where: { !$0.isEmpty }).map({ TopicTree.name(in: $0).lowercased() }) {
                case "project": pages.projects.insert(id)
                case "person":
                    pages.written.append(((id as NSString).lastPathComponent as NSString).deletingPathExtension)
                    pages.people[name] = pages.people[name].flatMap { values[$0]?[type]?.isEmpty == false ? $0 : nil } ?? id
                case nil:
                    pages.people[name] = pages.people[name] ?? id
                default: break
                }
            }
            var names: [String: String] = [:], on: [String: Set<Note.ID>] = [:]
            for (id, people) in Array(found.people) + Array(found.authors) {
                for name in people { names[name.lowercased()] = names[name.lowercased()] ?? name; on[name.lowercased(), default: []].insert(id) }
            }
            for name in pages.written where names[name.lowercased()] == nil { names[name.lowercased()] = name }
            let counts = on.mapValues(\.count)
            return (pages, names, counts, PeopleIndex(names: names.values, known: Set(pages.written), mentions: counts, surnames: surnames))
        }.value
        guard generation == vaultGeneration else { return }
        let changedPages = self.pages != pages
        self.pages = pages
        if changedPages || found.people != peopleByNote || found.authors != authorsByNote || found.other != otherNames || personNames.isEmpty {
            (peopleByNote, authorsByNote, otherNames) = (found.people, found.authors, found.other)
            objectWillChange.send()
            (personNames, personCounts, peopleIndex) = (names, counts, people)
            listVersion += 1
        }
        if found.topics != topicsByNote { topicsByNote = found.topics }
        if found.types != typesByNote { typesByNote = found.types; listVersion += 1 }
    }

    /// Reads the tree again (another device may have changed it). False, keeping the one read
    /// before, if the file can't be read: then nothing writes over it.
    @discardableResult
    func loadTopics() -> Bool {
        guard let root else { return false }
        let url = root.appendingPathComponent(TopicTree.path)
        var loaded = TopicTree()
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                loaded = try TopicTree(json: Data(contentsOf: url))
            } catch {
                PointLog.problem("couldn't read the tags' tree: \(error.localizedDescription)")
                return false
            }
            loaded = joiningConflicts(of: loaded, at: url)
        }
        if loaded != topicTree { topicTree = loaded }
        return true
    }

    /// Two devices changed the tree before either had the other's: iCloud keeps one and hides
    /// the other, so its topics are put in with this one's, and only once that's saved is the
    /// hidden one let go. One that can't be read stays.
    private func joiningConflicts(of tree: TopicTree, at url: URL) -> TopicTree {
        guard let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !versions.isEmpty else { return tree }
        var joined = tree, read: [NSFileVersion] = []
        for version in versions {
            guard let data = try? Data(contentsOf: version.url), let other = try? TopicTree(json: data) else { continue }
            joined = joined.merged(with: other)
            read.append(version)
        }
        do {
            if joined != tree { try joined.json().write(to: url, options: .atomic) }
            for version in read {
                version.isResolved = true
                try? version.remove()
            }
            return joined
        } catch {
            PointLog.problem("couldn't join two devices' tag trees: \(error.localizedDescription)")
            return tree
        }
    }

    /// Changes the tree, as last saved, and saves it, if that changed anything. Says whether
    /// it's as asked now.
    /// Said in a notice with an Undo, if `done` is given.
    @discardableResult
    func changeTopics(_ problem: String, done: String? = nil, _ change: (inout TopicTree) -> Void) -> Bool {
        guard let root else { return false }
        guard loadTopics() else {
            Self.showProblem(problem, detail: "Point couldn’t read \(TopicTree.path), so it left it as it is.")
            return false
        }
        var changed = topicTree
        change(&changed)
        guard changed != topicTree else { return true }
        do {
            let url = root.appendingPathComponent(TopicTree.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try changed.json().write(to: url, options: .atomic)
            let before = topicTree
            topicTree = changed
            if let done {
                topicsBeforeChange = (before, changed)
                vaultChangeNotice = VaultChangeNotice(text: done, canUndo: true, symbol: "tag", undoesTopics: true)
            }
            return true
        } catch {
            Self.showProblem(problem, error)
            return false
        }
    }

    /// The tree before the last change to it, and after, for its Undo.
    private var topicsBeforeChange: (before: TopicTree, after: TopicTree)?

    /// Puts the tree back as it was, if it hasn't been changed since (on another device, say).
    func undoTopicChange() {
        guard let change = topicsBeforeChange else { return }
        topicsBeforeChange = nil
        guard loadTopics(), topicTree == change.after else {
            vaultChangeNotice = VaultChangeNotice(text: "The tags have changed since, so they were left as they are", canUndo: false)
            return
        }
        if changeTopics("Couldn’t undo the change to the tags", { $0 = change.before }) {
            vaultChangeNotice = VaultChangeNotice(text: "Undone", canUndo: false)
        }
    }

    /// A tag renamed across the vault, with the tree before and after, for its Undo.
    private var topicsBeforeRename: (old: String, new: String, before: TopicTree, after: TopicTree)?

    /// A tag's place in the tree follows its new name, as do the pages open on it.
    private func topicRenamed(_ old: String, to new: String) {
        guard old != new else { return }
        renameKnownTag(old, to: new)
        if topicTree.contains(old) { changeTopics("Couldn’t rename the tag in the vault’s list of tags") { $0.rename(old, to: new) } }
        NotificationCenter.default.post(name: .pointNoteMoved, object: self, userInfo: ["old": Subject.tag(topicSpelling(old)).pageID, "new": Subject.tag(new).pageID])
    }

    /// Notes' tags as they'll be, known at once, before the index has read the notes again.
    private func renameKnownTag(_ old: String, to new: String) {
        func renamed(_ tags: [Note.ID: [String]]) -> [Note.ID: [String]] {
            tags.mapValues { tags in tags.contains { $0.caseInsensitiveCompare(old) == .orderedSame } ? tags.map { $0.caseInsensitiveCompare(old) == .orderedSame ? new : $0 } : tags }
        }
        topicsByNote = renamed(topicsByNote)
        indexedTags = renamed(indexedTags)
    }

    /// The values a property's value takes in, as well as itself: the tags nested in one.
    func values(nestedIn value: String, of property: String) -> [String] {
        property.lowercased() == TopicTree.property ? topicTree.nested(in: value) : []
    }

    /// A filter's text, read as this vault has it: its properties, and its tags' tree.
    func filter(_ text: String) -> FilterText {
        FilterText(text, nested: { values(nestedIn: $1, of: $0) }) { isProperty($0) }
    }

    func savedFilter(_ id: String) -> SidebarSettings.SavedFilter? { sidebar.filter(id) }

    /// The filters listed under a folder, or at the sidebar's top level (nil), as places.
    func savedFilters(under folder: String?) -> [SidebarPlace] {
        guard !sidebar.filters.isEmpty else { return [] }
        return sidebar.filters(under: folder) { folderTree.noteCounts[$0] != nil }.map { .saved($0.id) }
    }

    /// Every note in a folder, and in the folders inside it: the whole vault for "".
    func notes(inside folder: String) -> [Note] {
        guard !folder.isEmpty else { return notes }
        if insideCache.version != listVersion { insideCache = (listVersion, [:]) }
        if let known = insideCache.lists[folder] { return known }
        let prefix = folder + "/"
        let found = notes.filter { $0.id.hasPrefix(prefix) }
        insideCache.lists[folder] = found
        return found
    }

    private var insideCache: (version: Int, lists: [String: [Note]]) = (-1, [:])

    /// Those of these notes that meet a filter, but for what only the list knows (the note
    /// open in it). Nil until the index has answered.
    func notes(_ notes: [Note], matching filter: FilterText) -> [Note]? {
        var ids: Set<Note.ID>?
        if !filter.filters.isEmpty {
            guard let found = noteIDs(matching: NoteQuery(filter.filters, sort: [])) else { return nil }
            ids = Set(found)
        }
        var worded: Set<Note.ID> = []
        if let text = filter.text {
            guard let found = noteIDs(matching: NoteQuery([text], sort: [])) else { return nil }
            worded = Set(found)
        }
        let looks = listLooks
        return notes.filter { note in
            if let ids, !ids.contains(note.id) { return false }
            guard filter.matchesTitle(note.title) || worded.contains(note.id) else { return false }
            guard let unread = filter.unread else { return true }
            let look = looks[note.id]
            return unread ? look?.isUnread == true : look?.readProperty != nil && look?.isUnread != true
        }
    }

    /// The notes a saved filter finds, as last known: kept until the notes, or what the index
    /// finds, change.
    private func savedNotes(_ id: String) -> [Note] {
        guard let saved = savedFilter(id) else { return [] }
        let version = (listVersion, queryVersion, indexGeneration)
        if savedCache.version != version { savedCache = (version, [:]) }
        if let known = savedCache.lists[id] { return known }
        // Read once a day, not each time: `@today` is asked of the index as a time.
        let day = Calendar.current.startOfDay(for: Date())
        let filter: FilterText
        if let read = savedTexts[id], read.terms == saved.terms, read.day == day, read.version == listVersion {
            filter = read.filter
        } else {
            filter = self.filter(saved.terms.joined(separator: " "))
            savedTexts[id] = (saved.terms, day, listVersion, filter)
        }
        guard let found = notes(notes(inside: saved.folder ?? ""), matching: filter) else { return [] }
        savedCache.lists[id] = found
        return found
    }

    private var savedCache: (version: (Int, Int, Int), lists: [String: [Note]]) = ((-1, -1, -1), [:])
    private var savedTexts: [String: (terms: [String], day: Date, version: Int, filter: FilterText)] = [:]

    /// Whether the vault has a property by this name (any case).
    func isProperty(_ name: String) -> Bool {
        if propertyNamesCache?.version != listVersion { propertyNamesCache = (listVersion, Set(propertySummaries.map(\.id))) }
        return propertyNamesCache?.names.contains(name.lowercased()) ?? false
    }

    private var propertyNamesCache: (version: Int, names: Set<String>)?

    /// A value as the vault's notes write it, given as it's shown: `[[Housing]]` for Housing,
    /// where most notes link it.
    func writtenValue(_ shown: String, of property: String) -> String {
        (propertyValues[property.lowercased()] ?? [])
            .filter { NoteKinds.shownValue($0.value).caseInsensitiveCompare(shown) == .orderedSame }
            .max { $0.count < $1.count }?.value ?? shown
    }

    /// The properties whose values differ between two versions of a note, as the later one
    /// names them.
    static func changedKeys(from old: String, to new: String) -> [String] {
        let before = Dictionary((Frontmatter.parse(old)?.properties ?? []).map { ($0.key.lowercased(), $0.values) }, uniquingKeysWith: { first, _ in first })
        let after = Frontmatter.parse(new)?.properties ?? []
        var keys = after.filter { before[$0.key.lowercased()] != $0.values }.map(\.key)
        let kept = Set(after.map { $0.key.lowercased() })
        keys += (Frontmatter.parse(old)?.properties ?? []).filter { !kept.contains($0.key.lowercased()) }.map(\.key)
        return keys
    }

    func togglePin(_ place: SidebarPlace) {
        if let index = pins.firstIndex(of: place) { pins.remove(at: index) } else { pins.append(place) }
        if let root { UserDefaults.standard.set(pins.map(\.key), forKey: "pins." + Self.vaultKey(root)) }
    }

    // MARK: Templates and attachments

    /// A folder the vault's settings give a job: shown as a place of its own at the top of the
    /// sidebar, not in the folder tree.
    enum SpecialFolder: CaseIterable {
        case templates, attachments
        var title: String { self == .templates ? "Templates" : "Attachments" }
        var symbol: String { self == .templates ? "doc.on.doc" : "paperclip" }
    }

    /// The templates folder and the attachments folder, from Obsidian's settings, where they
    /// exist. Attachments only when they all go to one folder (not beside each note).
    @Published private(set) var specialFolders: [(kind: SpecialFolder, path: String)] = []
    /// Folders left out of the tree: the special ones, and a folder holding nothing but them
    /// (no notes or images of its own, and no other folders).
    private(set) var hiddenFolders: Set<String> = []

    func specialFolder(at path: String) -> SpecialFolder? { specialFolders.first { $0.path == path }?.kind }

    /// What the sidebar counts for a place: its notes, and for the attachments folder, which
    /// holds images rather than notes, its images too (in folders inside it as well).
    func sidebarCount(of place: SidebarPlace) -> Int {
        guard case .folder(let path) = place, specialFolder(at: path) == .attachments else { return noteCount(of: place) }
        if let cached = attachmentCount, cached.images == images.count, cached.path == path { return noteCount(of: place) + cached.count }
        let prefix = path + "/"
        let count = images.count { $0.path.hasPrefix(prefix) }
        attachmentCount = (path, images.count, count)
        return noteCount(of: place) + count
    }

    /// The attachments folder's images, counted once until images come or go.
    private var attachmentCount: (path: String, images: Int, count: Int)?

    private func refreshSpecialFolders() {
        func cleaned(_ path: String) -> String { path.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
        let attachments = settings.attachmentFolder
        let candidates: [(SpecialFolder, String)] = [
            (.templates, cleaned(settings.templatesFolder)),
            (.attachments, attachments.hasPrefix("./") ? "" : cleaned(attachments)),
        ]
        let found = candidates.filter { !$0.1.isEmpty && folderTree.noteCounts[$0.1] != nil }
        var hidden = Set(found.map(\.1))
        // Up from each, the folders left with nothing showing once it's gone.
        if !hidden.isEmpty {
            let imageFolders = Set(images.map { ($0.path as NSString).deletingLastPathComponent })
            var changed = true
            while changed {
                changed = false
                for path in hidden {
                    let parent = FolderTree.parent(of: path)
                    guard !parent.isEmpty, !hidden.contains(parent) else { continue }
                    let subfolders = folderTree.subfolders(of: parent)
                    let ownNotes = (folderTree.noteCounts[parent] ?? 0) - subfolders.reduce(0) { $0 + (folderTree.noteCounts[$1] ?? 0) }
                    if ownNotes == 0, !imageFolders.contains(parent), subfolders.allSatisfy(hidden.contains) {
                        hidden.insert(parent)
                        changed = true
                    }
                }
            }
        }
        let special = found.map { (kind: $0.0, path: $0.1) }
        if special.map(\.path) != specialFolders.map(\.path) || special.map(\.kind) != specialFolders.map(\.kind) { specialFolders = special }
        if hidden != hiddenFolders { hiddenFolders = hidden; objectWillChange.send() }
    }

    /// The vault's top level, then its folders as a tree.
    var folderNodes: [VaultModel.PlaceNode] {
        func nodes(in path: String) -> [VaultModel.PlaceNode]? {
            let subfolders = sortedFolders(folderTree.subfolders(of: path))
            guard !subfolders.isEmpty else { return nil }
            return subfolders.map { VaultModel.PlaceNode(place: .folder($0), name: FolderTree.name(of: $0), children: nodes(in: $0)) }
        }
        let rootName = root?.lastPathComponent ?? "Vault"
        return [VaultModel.PlaceNode(place: .allNotes, name: rootName, children: nil)] + (nodes(in: "") ?? [])
    }

    /// Tags as a tree, in the chosen order.
    var tagNodes: [VaultModel.PlaceNode] {
        func nodes(under parent: String?) -> [VaultModel.PlaceNode]? {
            let entries = parent.map { tagTree.children(of: $0) } ?? tagTree.entries.filter { $0.depth == 0 }
            guard !entries.isEmpty else { return nil }
            return sortedTags(entries).map { VaultModel.PlaceNode(place: .tag($0.tag), name: $0.name, children: nodes(under: $0.tag)) }
        }
        return nodes(under: nil) ?? []
    }

    // MARK: Windows

    /// The window in front.
    weak var activeWindow: VaultModel?
}

extension SidebarPlace {
    /// What the index is asked for the notes in a place made from properties.
    var query: NoteQuery? {
        switch self {
        case .property(let name): NoteQuery([.property(name, .exists)])
        case .propertyValue(let name, let value), .kind(let name, let value): NoteQuery([.property(name, .equals(value))])
        default: nil
        }
    }

    /// A saved filter.
    var isSaved: Bool {
        if case .saved = self { return true }
        return false
    }

    /// Whether it unfolds in the sidebar to show what's inside it (folders and tags do, and
    /// Tags itself).
    var unfolds: Bool {
        switch self {
        case .folder, .tag, .tags: true
        default: false
        }
    }

    /// A property's value: drawn in secondary colour, like a tag.
    var isPropertyValue: Bool {
        if case .propertyValue = self { return true }
        return false
    }

    /// Made from properties: shown in their own section, in secondary colour like tags.
    var isProperty: Bool {
        switch self {
        case .properties, .property, .propertyValue: true
        default: false
        }
    }
}
