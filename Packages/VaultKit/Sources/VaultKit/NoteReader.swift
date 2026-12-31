import Foundation

public enum NoteReader {
    public enum ReadError: Error, LocalizedError {
        /// The note is in iCloud but not on this device yet. A download has been requested.
        case notDownloaded
        /// The file isn't valid UTF-8, so editing it couldn't keep its bytes exactly.
        case notLossless

        public var errorDescription: String? {
            switch self {
            case .notDownloaded: "This note is still downloading from iCloud."
            case .notLossless: "This file isn't plain UTF-8 text, so Point won't edit it. Open it in Obsidian instead."
            }
        }
    }

    /// Reads a note's text. If iCloud has evicted it, starts a download and throws
    /// `ReadError.notDownloaded`; scan again once the download finishes.
    public static func read(_ note: Note) throws -> String {
        // Check the disk rather than `note.isDownloaded`, which may be from an older scan.
        var url = note.url
        url.removeAllCachedResourceValues() // The status now, not when the URL was last asked.
        let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        guard FileManager.default.fileExists(atPath: note.url.path), !VaultScanner.isNotDownloaded(values) else {
            try? FileManager.default.startDownloadingUbiquitousItem(at: note.url)
            throw ReadError.notDownloaded
        }
        return try read(contentsOf: note.url)
    }

    /// Brings a file's contents to the device now, as reading it would, without reading it:
    /// a coordinated read, which iCloud serves at once (a requested download can wait).
    public static func fetch(_ url: URL) {
        _ = try? coordinated(url) { _ in true }
    }

    /// Whether a file's contents are on the device, so reading it won't wait for iCloud. (A file
    /// that isn't there at all isn't: iCloud may have left a placeholder for it.)
    public static func isOnDevice(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && info.st_flags & VaultScanner.datalessFlag == 0
    }

    /// Reads a file's text, refusing anything that wouldn't write back byte-for-byte.
    public static func read(contentsOf url: URL) throws -> String {
        let data = try coordinated(url) { try Data(contentsOf: $0) }
        let text = String(decoding: data, as: UTF8.self)
        // Decoding replaces invalid bytes, so a mismatch means the file isn't valid UTF-8.
        guard Data(text.utf8) == data else { throw ReadError.notLossless }
        return text
    }

    static func coordinated<T>(_ url: URL, _ read: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try read(url) }
        }
        if let coordinationError { throw coordinationError }
        return try result!.get()
    }
}
