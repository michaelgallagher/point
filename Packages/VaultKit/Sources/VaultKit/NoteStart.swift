import Darwin
import Foundation
import Synchronization

/// A note's frontmatter, read from the start of its file without the rest: every note's title is
/// read this way each time the vault is, so it's quick, and stops at the first sign there's none.
enum NoteStart {
    /// What tells a file from the same one changed since: when anything about it last changed
    /// (which, unlike its modified date, nothing can put back), and its size.
    private struct Stamp: Equatable {
        let file: UInt64, seconds: Int, nanoseconds: Int, size: Int64

        init(_ info: stat) {
            (file, seconds, nanoseconds, size) = (info.st_ino, info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec, info.st_size)
        }
    }

    /// Titles read before, by path, so only files changed since are opened again.
    private static let known = Mutex<[String: (stamp: Stamp, title: String?)]>([:])

    enum Title: Equatable {
        case title(String), none
        /// It can't be read, or iCloud has taken its text off this device.
        case unknown
    }

    /// The `title:` a note's file gives.
    static func title(of url: URL) -> Title {
        let path = url.path
        var info = stat()
        guard stat(path, &info) == 0, info.st_flags & VaultScanner.datalessFlag == 0 else { return .unknown }
        let stamp = Stamp(info)
        if let found = known.withLock({ $0[path] }), found.stamp == stamp { return found.title.map(Title.title) ?? .none }
        guard let frontmatter = frontmatter(of: url) else { return .unknown }
        let title = NoteNames.title(in: frontmatter)
        known.withLock { $0[path] = (stamp, title) }
        return title.map(Title.title) ?? .none
    }

    /// Nil if the file can't be read, or iCloud has taken its text off this device: reading it
    /// would wait for the download. Empty (no properties) for a note that gives no title.
    private static func frontmatter(of url: URL) -> Frontmatter? {
        let file = open(url.path, O_RDONLY | O_NONBLOCK)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_flags & VaultScanner.datalessFlag == 0 else { return nil }
        let none = Frontmatter.none
        // Nearly all end in the first read; a long one (hundreds of values) in the second.
        for length in [8_192, 1_048_576] {
            let size = min(length, Int(info.st_size))
            guard size > 3 else { return none }
            var bytes = [UInt8](repeating: 0, count: size)
            let count = bytes.withUnsafeMutableBytes { pread(file, $0.baseAddress, size, 0) }
            guard count >= 0 else { return nil }
            bytes.removeLast(size - count)
            switch frontmatter(in: bytes) {
            case .found(let frontmatter): return frontmatter
            case .none: return none
            case .unfinished: if size == Int(info.st_size) { return none }
            }
        }
        return none
    }

    private enum Found { case found(Frontmatter), none, unfinished }

    /// The block as `Frontmatter.parse` has it, without making text of a note that gives no title.
    private static func frontmatter(in bytes: [UInt8]) -> Found {
        let fence = Array("---".utf8), otherFence = Array("...".utf8), title = Array("title".utf8)
        func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 || byte == 0x0D }
        /// The line from `start`, without the spaces around it, and where the next starts.
        func line(from start: Int) -> (content: ArraySlice<UInt8>, next: Int, isWhole: Bool) {
            let end = bytes[start...].firstIndex(of: 0x0A)
            var content = bytes[start..<(end ?? bytes.count)].drop(while: isSpace)
            while let last = content.last, isSpace(last) { content.removeLast() }
            return (content, end.map { $0 + 1 } ?? bytes.count, end != nil)
        }
        let first = line(from: 0)
        guard first.content.elementsEqual(fence) else { return .none }
        var hasTitle = false
        var start = first.next
        while start < bytes.count {
            let (content, next, isWhole) = line(from: start)
            if content.elementsEqual(fence) || content.elementsEqual(otherFence) {
                guard hasTitle else { return .none }
                return Frontmatter.parse(String(decoding: bytes[..<next], as: UTF8.self)).map(Found.found) ?? .none
            }
            // (Bit 5 set is lowercase.)
            if content.count > title.count, zip(content, title).allSatisfy({ $0 | 0x20 == $1 }) { hasTitle = true }
            guard isWhole else { return .unfinished }
            start = next
        }
        return .unfinished
    }
}
