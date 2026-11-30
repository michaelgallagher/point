import Foundation
import VaultKit

/// Where the reader was in each note, kept on the device (outside the vault), by note.
/// Not synced between devices: each has its own.
@MainActor
public final class ReadingPlaces {
    private let file: URL
    private var places: [String: Reading.Place]
    /// The most kept; the oldest go first.
    private static let limit = 500
    private var order: [String]

    public init(file: URL) {
        self.file = file
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        places = saved?.places ?? [:]
        order = saved?.order.filter { saved?.places[$0] != nil } ?? []
    }

    private struct Saved: Codable {
        var places: [String: Reading.Place]
        var order: [String]
    }

    public func place(for id: Note.ID) -> Reading.Place? { places[id] }

    public func keep(_ place: Reading.Place, for id: Note.ID) {
        guard places[id] != place else { return }
        places[id] = place
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > Self.limit { places[order.removeFirst()] = nil }
        save()
    }

    /// A note read to the end and marked read: it opens at the top next time.
    public func forget(_ id: Note.ID) {
        guard places.removeValue(forKey: id) != nil else { return }
        order.removeAll { $0 == id }
        save()
    }

    /// A note renamed or moved: its place follows it.
    public func renamed(from id: Note.ID, to newID: Note.ID) {
        guard id != newID, let place = places.removeValue(forKey: id) else { return }
        places[newID] = place
        order = order.map { $0 == id ? newID : $0 }
        save()
    }

    /// Notes that are gone take their places with them.
    public func keepOnly(_ ids: Set<Note.ID>) {
        let kept = places.filter { ids.contains($0.key) }
        guard kept.count != places.count else { return }
        places = kept
        order = order.filter { kept[$0] != nil }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Saved(places: places, order: order)).write(to: file, options: .atomic)
    }
}
