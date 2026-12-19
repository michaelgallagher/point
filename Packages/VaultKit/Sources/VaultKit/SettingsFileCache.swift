import Foundation

/// How the vault's settings files are read: a file's bytes, or nil for a file that isn't there.
public typealias SettingsReading = @Sendable (URL) -> Data?

/// Copies of the vault's settings files (kinds, types, bookmarks, Obsidian's settings), kept
/// outside the vault, so a file Point can't read now reads as it last was rather than as
/// missing. In iCloud Drive a file can be taken off the device, and with no signal it can't
/// be read: before, home then lost its kinds, bookmarks and clips until the app was opened
/// again with a signal.
///
/// A file read is copied here; a file that can't be read (not downloaded, or the read fails)
/// gives its copy, and is asked for from iCloud; a file gone from a vault that's there is gone
/// here too.
public struct SettingsFileCache: Sendable {
    /// Where the copies are, in the app's own storage.
    public let folder: URL
    public let root: URL
    /// Every file read as if it weren't on the device (see `init`).
    let pretendsNotDownloaded: Bool

    /// `pretendsNotDownloaded`: every file read as if iCloud had taken it off the device, with
    /// no signal to bring it back (to try being offline in the Simulator).
    public init(folder: URL, root: URL, pretendsNotDownloaded: Bool = false) {
        self.folder = folder
        self.root = root
        self.pretendsNotDownloaded = pretendsNotDownloaded
    }

    /// Reads through the cache, for the settings loaders' `reading`.
    public var reading: SettingsReading { { data(at: $0) } }

    public func data(at url: URL) -> Data? {
        guard let copy = copyURL(for: url) else { return try? Data(contentsOf: url) }
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else {
            // The vault itself not there (not reachable for a moment): what was last read.
            guard files.fileExists(atPath: root.path) else { return try? Data(contentsOf: copy) }
            try? files.removeItem(at: copy)
            return nil
        }
        // Not on the device: reading it would wait on iCloud (the app froze at launch), and
        // fail with no signal. Its copy, if there is one, until it arrives (the presenter hears
        // of that, and the vault is read again).
        if pretendsNotDownloaded || !Self.isDownloaded(url) {
            try? files.startDownloadingUbiquitousItem(at: url)
            return try? Data(contentsOf: copy)
        }
        guard let data = try? Data(contentsOf: url) else { return try? Data(contentsOf: copy) }
        if (try? Data(contentsOf: copy)) != data {
            try? files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: copy, options: .atomic)
        }
        return data
    }

    /// The copy's place: the file's path in the vault, under `folder`. Nil for a file outside it.
    func copyURL(for url: URL) -> URL? {
        let rootParts = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parts = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return nil }
        return parts.dropFirst(rootParts.count).reduce(folder) { $0.appendingPathComponent($1, isDirectory: false) }
    }

    /// Whether the file is on the device (always, outside iCloud). The status now, not cached.
    static func isDownloaded(_ url: URL) -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        return !VaultScanner.isNotDownloaded(try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))
    }
}

extension SettingsFileCache {
    /// Reads straight from the vault, as before there was a cache (the Mac, and tests).
    public static let direct: SettingsReading = { try? Data(contentsOf: $0) }
}
