import Foundation

/// Finds every note in a vault, in all folders, as one flat list.
public enum VaultScanner {
    #if os(iOS)
    // On iOS a note iCloud hasn't downloaded keeps its own name (no `.icloud` placeholder), so
    // only its download status tells.
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey,
                                                    .ubiquitousItemDownloadingStatusKey]
    #else
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey]
    #endif

    /// Scans `root` recursively. Folders whose names start with a dot (`.obsidian`, `.trash`,
    /// `.git`) are skipped, as Obsidian does. Evicted iCloud files are included and marked
    /// as not downloaded.
    public static func scan(_ root: URL) throws -> [Note] {
        try scanWithFolders(root).notes
    }

    /// Scans `root` for its notes and also every folder (as paths from the root, such as
    /// `Projects/Archive`), including empty ones, which the notes alone wouldn't reveal.
    public static func scanWithFolders(_ root: URL) throws -> (notes: [Note], folders: [String]) {
        let scan = try scanAll(root)
        return (scan.notes, scan.folders)
    }

    /// Everything a scan finds: the notes, the folders, and the images.
    public struct Scan: Sendable {
        public var notes: [Note]
        public var folders: [String]
        public var images: [VaultImage]
    }

    /// Scans `root` for its notes, its folders, and its images (anywhere outside folders whose
    /// names start with a dot, as notes are).
    public static func scanAll(_ root: URL) throws -> Scan {
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true } // Skip unreadable items rather than failing the whole scan.
        ) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: root])
        }

        var notes: [Note] = []
        var folders: [String] = []
        var images: [VaultImage] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: keys)
            if values?.isDirectory == true {
                if name.hasPrefix(".") {
                    enumerator.skipDescendants()
                } else {
                    folders.append(url.pathComponents.suffix(enumerator.level).joined(separator: "/"))
                }
                continue
            }
            guard var (fileName, isDownloaded) = noteFileName(name) else {
                if let (imageName, isDownloaded) = imageFileName(name) {
                    let path = (url.pathComponents.suffix(enumerator.level).dropLast() + [imageName]).joined(separator: "/")
                    images.append(VaultImage(path: path, url: url.deletingLastPathComponent().appendingPathComponent(imageName),
                                             isDownloaded: isDownloaded))
                }
                continue
            }

            if isDownloaded, isNotDownloaded(values) { isDownloaded = false }
            let fileURL = url.deletingLastPathComponent().appendingPathComponent(fileName)
            // The enumerator may spell paths differently from `root` (for example /var versus
            // /private/var), so take the relative path from its depth, not by trimming a prefix.
            let folders = url.pathComponents.suffix(enumerator.level).dropLast()
            let modified = values?.contentModificationDate ?? .distantPast
            notes.append(Note(
                id: (folders + [fileName]).joined(separator: "/"),
                url: fileURL,
                title: NoteNames.shownTitle(name: String(fileName.dropLast(3)), url: fileURL, isDownloaded: isDownloaded),
                modified: modified,
                created: values?.creationDate ?? modified,
                isDownloaded: isDownloaded,
                size: isDownloaded ? values?.fileSize : nil
            ))
        }
        return Scan(notes: notes, folders: folders, images: images)
    }

    /// Whether iCloud says a file's contents aren't on this device (always false off iOS, where
    /// such a file is an `.icloud` placeholder instead). Reading one would wait for its download.
    static func isNotDownloaded(_ values: URLResourceValues?) -> Bool {
        #if os(iOS)
        values?.ubiquitousItemDownloadingStatus == .notDownloaded
        #else
        false
        #endif
    }

    /// An image's file name, and whether it's local (not an evicted iCloud placeholder).
    static func imageFileName(_ name: String) -> (String, Bool)? {
        if name.hasPrefix(".") {
            guard name.hasSuffix(".icloud") else { return nil }
            let inner = String(name.dropFirst().dropLast(".icloud".count))
            return VaultImages.isImage(inner) && !inner.hasPrefix(".") ? (inner, false) : nil
        }
        return VaultImages.isImage(name) ? (name, true) : nil
    }

    /// Maps a filename on disk to the note's filename and whether its contents are local.
    ///
    /// `Idea.md` gives `("Idea.md", true)`. An iCloud placeholder for an evicted file,
    /// `.Idea.md.icloud`, gives `("Idea.md", false)`. Anything else gives nil.
    static func noteFileName(_ name: String) -> (String, Bool)? {
        if name.hasPrefix(".") {
            guard name.hasSuffix(".icloud") else { return nil }
            let inner = String(name.dropFirst().dropLast(".icloud".count))
            return isMarkdown(inner) ? (inner, false) : nil
        }
        return isMarkdown(name) ? (name, true) : nil
    }

    private static func isMarkdown(_ name: String) -> Bool {
        name.count > 3 && !name.hasPrefix(".") && name.lowercased().hasSuffix(".md")
    }
}
