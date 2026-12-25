import Foundation

/// Whole copies of the vault, one a day, kept outside it and outside iCloud (in the app's own
/// storage): for when something's gone wrong with many notes at once, or with iCloud. Nothing's
/// ever written to the vault. The latest `limit` are kept.
public struct VaultCopies: Sendable {
    public struct Copy: Equatable, Sendable {
        public let url: URL
        public let made: Date
    }

    public struct Made: Equatable, Sendable {
        public let copy: Copy
        public let notes: Int
        /// Files iCloud had taken off this Mac that couldn't be fetched, nor found in the copy
        /// before: not in this one.
        public let missing: [String]
        /// Far fewer notes than the copy before, so no old copies were removed.
        public let hasShrunk: Bool
    }

    public enum Problem: LocalizedError {
        case noNotes
        public var errorDescription: String? { "The vault has no notes in it, or can’t be read." }
    }

    /// The folder holding this vault's copies, a folder for each, named by when it was made.
    public let folder: URL
    public let limit: Int

    public init(storage: URL, vaultKey: String, limit: Int = 14) {
        folder = storage.appendingPathComponent(vaultKey, isDirectory: true)
        self.limit = limit
    }

    /// Newest first. (Anything else in the folder, one cut short among them, isn't one.)
    public func all() -> [Copy] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name in
            Self.formatter().date(from: name).map { Copy(url: folder.appendingPathComponent(name, isDirectory: true), made: $0) }
        }.sorted { $0.made > $1.made }
    }

    /// Copies the vault, unless there's a copy from the same day.
    @discardableResult
    public func makeDaily(of root: URL, now: Date = Date(), calendar: Calendar = .current) throws -> Made? {
        let before = all()
        guard !before.contains(where: { calendar.isDate($0.made, inSameDayAs: now) }) else { return nil }
        let files = FileManager.default
        // Under another name until it's whole, so one cut short is never taken for a good one.
        let partial = folder.appendingPathComponent("Partial", isDirectory: true)
        try? files.removeItem(at: partial)
        try files.createDirectory(at: partial, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: partial) }
        let (notes, missing) = try copy(root, to: partial, before: before.first)
        guard notes > 0 else { throw Problem.noNotes }
        let url = folder.appendingPathComponent(Self.formatter().string(from: now), isDirectory: true)
        try files.moveItem(at: partial, to: url)
        let hasShrunk = before.first.map { notes * 10 < Self.noteCount(in: $0.url) * 9 } ?? false
        if !hasShrunk { for old in all().dropFirst(limit) { try? files.removeItem(at: old.url) } }
        return Made(copy: Copy(url: url, made: now), notes: notes, missing: missing, hasShrunk: hasShrunk)
    }

    private func copy(_ root: URL, to target: URL, before: Copy?) throws -> (notes: Int, missing: [String]) {
        let files = FileManager.default
        var problem: Error?, notes = 0, missing: [String] = []
        guard let found = files.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .producesRelativePathURLs,
                                           errorHandler: { problem = $1; return false }) else { throw Problem.noNotes }
        for case let url as URL in found {
            let path = url.relativePath, to = target.appendingPathComponent(path)
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            // (Links elsewhere aren't the vault's.)
            if values?.isSymbolicLink == true || url.lastPathComponent == ".DS_Store" { continue }
            if values?.isDirectory == true {
                try files.createDirectory(at: to, withIntermediateDirectories: true)
                continue
            }
            do {
                // One iCloud has taken off this Mac is read, which fetches it: copied as it is,
                // the copy would be as empty. (The rest take no room, on the same disk.)
                if SettingsFileCache.isDownloaded(url) { try files.copyItem(at: url, to: to) } else { try Data(contentsOf: url).write(to: to) }
            } catch {
                // Gone or renamed since the folder was listed: not missing.
                guard files.fileExists(atPath: url.path) else { continue }
                guard let before, (try? files.copyItem(at: before.url.appendingPathComponent(path), to: to)) != nil else {
                    missing.append(path)
                    continue
                }
            }
            if url.pathExtension.lowercased() == "md" { notes += 1 }
        }
        if let problem { throw problem }
        return (notes, missing)
    }

    private static func noteCount(in folder: URL) -> Int {
        guard let found = FileManager.default.enumerator(atPath: folder.path) else { return 0 }
        return found.reduce(0) { $0 + (($1 as? String)?.lowercased().hasSuffix(".md") == true ? 1 : 0) }
    }

    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        formatter.isLenient = false
        return formatter
    }
}
