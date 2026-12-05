import ClipKit
import CryptoKit
import Foundation
import SwiftUI
import VaultKit

/// Which vault the phone uses: Point's own folder, or one chosen in Files (the Obsidian vault
/// in iCloud Drive). The chosen folder is kept as a bookmark across launches. Choosing another
/// makes a new `PhoneStore` for it, so nothing read from one vault is used on another.
@MainActor
final class VaultChoice: ObservableObject {
    /// The vault's store, once the vault's been opened: nil at launch, until the chosen folder's
    /// been found (the launch cover shows meanwhile).
    @Published private(set) var store: PhoneStore?
    /// Why the chosen vault couldn't be opened at launch (Point's own folder is used instead).
    @Published var problem: String?
    /// The chosen folder, while Point has access to it.
    private var accessed: URL?
    /// A clip asked for before the store was made, for it to make.
    private var pendingClip: ClipRequest?

    nonisolated private static let bookmarkKey = "vaultBookmark"

    init() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else {
            store = PhoneStore()
            return
        }
        // Found off the main thread: in iCloud Drive, finding the folder waits as long as iCloud
        // does, and iOS stops an app that takes 20 seconds to show its first screen.
        Task { await open(bookmark) }
    }

    private func open(_ bookmark: Data) async {
        let start = CACurrentMediaTime()
        let opened = await Task.detached(priority: .userInitiated) { Self.resolve(bookmark) }.value
        switch opened {
        case .success(let (url, key)):
            accessed = url
            PhoneVault.use(url, key: key)
        case .failure(let error):
            // Kept, to try again next launch; Settings can choose it again.
            problem = "Point couldn’t open your vault (\(error.localizedDescription)), so it’s showing its own folder. Choose the vault again in Settings."
        }
        let ms = Int((CACurrentMediaTime() - start) * 1000)
        store = PhoneStore()
        PhoneVault.log("opened the vault in \(ms) ms, \(Int((CACurrentMediaTime() - PhoneVault.launched) * 1000)) ms after launch")
        if let pendingClip {
            self.pendingClip = nil
            store?.clip(pendingClip)
        }
    }

    /// The chosen folder from its bookmark, with access to it, and its key.
    nonisolated private static func resolve(_ bookmark: Data) -> Result<(URL, String), Error> {
        Result {
            let (url, isStale) = try VaultLocation.resolve(bookmark)
            guard url.startAccessingSecurityScopedResource() || FileManager.default.isReadableFile(atPath: url.path) else {
                throw CocoaError(.fileReadNoPermission)
            }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
                url.stopAccessingSecurityScopedResource()
                throw CocoaError(.fileReadNoSuchFile)
            }
            if isStale, let fresh = try? VaultLocation.bookmark(for: url) {
                UserDefaults.standard.set(fresh, forKey: bookmarkKey)
            }
            return (url, key(for: url))
        }
    }

    /// Clips the page at `request`'s address, now or once the vault's open.
    func clip(_ request: ClipRequest) {
        if let store { store.clip(request) } else { pendingClip = request }
    }

    /// The vault's name, as Files shows it.
    var name: String { PhoneVault.isOwnFolder ? "Point’s own folder" : PhoneVault.root.lastPathComponent }
    var isOwnFolder: Bool { PhoneVault.isOwnFolder }

    /// Uses a folder chosen in Files (from `fileImporter`, which gives access to it).
    func choose(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        let bookmark: Data
        do {
            bookmark = try VaultLocation.bookmark(for: url)
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw error
        }
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
        switchTo(url, key: Self.key(for: url), accessing: url)
    }

    /// Goes back to Point's own folder. The chosen vault is forgotten (and untouched).
    func useOwnFolder() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        switchTo(PhoneVault.ownFolder, key: PhoneVault.ownKey, accessing: nil)
    }

    private func switchTo(_ root: URL, key: String, accessing url: URL?) {
        // The open note's edits saved first, into the vault they belong to.
        NotificationCenter.default.post(name: .phoneSaveNow, object: nil)
        store?.stopWatching()
        if let accessed, accessed != url { accessed.stopAccessingSecurityScopedResource() }
        accessed = url
        problem = nil
        PhoneVault.use(root, key: key)
        store = PhoneStore()
    }

    /// A short, stable key for a chosen folder, from where it is.
    nonisolated private static func key(for url: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let digest = SHA256.hash(data: Data(path.utf8))
        return "vault-" + digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}

extension Notification.Name {
    /// Every open note saves its edits now (the vault is about to change).
    static let phoneSaveNow = Notification.Name("PhoneSaveNow")
    /// The vault has been read again: an open note with no edits takes in any change to its file.
    static let phoneVaultScanned = Notification.Name("PhoneVaultScanned")
}

/// Told by the system when anything in the vault's folder changes: a note edited on the Mac
/// arriving through iCloud, or a download finishing. `changed` is called on the main queue,
/// at most once a second, with the files changed since (nil: the folder itself, so anything).
/// `conflicted`, at once, with a note iCloud has found changed on two devices before either synced.
final class VaultPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue = .main
    private let changed: @MainActor (Set<URL>?) -> Void
    private let conflicted: @MainActor (URL) -> Void
    private var pending: DispatchWorkItem?
    /// The files heard of since `changed` was last called; nil once the folder itself is.
    private var urls: Set<URL>? = []

    init(root: URL, changed: @escaping @MainActor (Set<URL>?) -> Void, conflicted: @escaping @MainActor (URL) -> Void) {
        presentedItemURL = root
        self.changed = changed
        self.conflicted = conflicted
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func stop() { NSFileCoordinator.removeFilePresenter(self) }

    func presentedSubitemDidChange(at url: URL) { schedule([url]) }
    func presentedSubitemDidAppear(at url: URL) { schedule([url]) }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { schedule([oldURL, newURL]) }
    func presentedItemDidChange() { schedule(nil) }
    func presentedSubitem(at url: URL, didGain version: NSFileVersion) {
        if version.isConflict { MainActor.assumeIsolated { conflicted(url) } }
        schedule([url])
    }
    func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping @Sendable (Error?) -> Void) {
        completionHandler(nil)
        schedule([url])
    }

    private func schedule(_ changedURLs: Set<URL>?) {
        if let changedURLs { urls?.formUnion(changedURLs) } else { urls = nil }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let heard = urls
            urls = []
            MainActor.assumeIsolated { changed(heard) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
