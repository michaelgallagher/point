import Foundation

/// Changes to the vault's bookmarks made while `.obsidian/bookmarks.json` couldn't be changed:
/// iCloud had taken it off the device and there was no signal to bring it back, so it couldn't
/// be read (it's changed in place, keeping what Point doesn't know). Kept in the app's own
/// storage, shown at once (`applied`), and written into the file, in order, once it can be
/// (`flush`). Before, the change was lost.
public struct PendingBookmarks: Sendable {
    public enum Change: Codable, Equatable, Sendable {
        case add(String)
        case remove(String)
        case rename(String, to: String)
        case reorder([String])
    }

    /// Where the changes are kept, between launches.
    public let file: URL
    public private(set) var changes: [Change]

    public init(file: URL) {
        self.file = file
        changes = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Change].self, from: $0) } ?? []
    }

    public var isEmpty: Bool { changes.isEmpty }

    /// Makes a change: written into the vault's file now if it can be (and those waiting
    /// before it are), else kept to write later. True if it was written.
    @discardableResult
    public mutating func make(_ change: Change, vault root: URL, pretendsNotDownloaded: Bool = false) -> Bool {
        changes.append(change)
        flush(vault: root, pretendsNotDownloaded: pretendsNotDownloaded)
        return changes.isEmpty
    }

    /// Writes the waiting changes into the vault's file, in order, as far as it can: the first
    /// that can't be written, and those after it, wait. How many were written.
    @discardableResult
    public mutating func flush(vault root: URL, pretendsNotDownloaded: Bool = false) -> Int {
        guard !changes.isEmpty else { return 0 }
        let url = ObsidianBookmarks.file(in: root)
        var written = 0
        // Not on the device: reading it would wait on iCloud, or fail with no signal.
        if FileManager.default.fileExists(atPath: url.path), pretendsNotDownloaded || !SettingsFileCache.isDownloaded(url) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        } else {
            for change in changes {
                do {
                    switch change {
                    case .add(let path): try ObsidianBookmarks.add(path, vault: root)
                    case .remove(let path): try ObsidianBookmarks.remove(path, vault: root)
                    case .rename(let path, let newPath): try ObsidianBookmarks.rename(path, to: newPath, vault: root)
                    case .reorder(let paths): try ObsidianBookmarks.reorder(paths, vault: root)
                    }
                    written += 1
                } catch {
                    break
                }
            }
            changes.removeFirst(written)
        }
        save()
        return written
    }

    /// The bookmarks as they'll be once the waiting changes are written.
    public func applied(to bookmarks: [ObsidianBookmarks.Bookmark]) -> [ObsidianBookmarks.Bookmark] {
        changes.reduce(bookmarks) { bookmarks, change in
            switch change {
            case .add(let path):
                bookmarks.contains { $0.path == path } ? bookmarks : bookmarks + [.init(path: path, title: nil)]
            case .remove(let path):
                bookmarks.filter { $0.path != path }
            case .rename(let path, let newPath):
                bookmarks.map { $0.path == path ? .init(path: newPath, title: $0.title) : $0 }
            case .reorder(let paths):
                // Those named in their new order; any not named after them, as they were.
                paths.compactMap { path in bookmarks.first { $0.path == path } }
                    + bookmarks.filter { !paths.contains($0.path) }
            }
        }
    }

    private func save() {
        if changes.isEmpty {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(changes).write(to: file, options: .atomic)
    }
}
