import CryptoKit
import Foundation
import FoundationModels
import IndexKit

/// A short summary of an earlier note by Apple Intelligence, on the Mac, for recall's "Last
/// time": what was discussed, agreed and left to do, for notes written freely, where rules find
/// little (see `RecallHighlights`). Each point keeps the line of the note it came from, to show
/// and to open the note at.
///
/// Made only when asked (as the panel shows last time), and kept outside the vault, in
/// Application Support, by the note's text: a note that hasn't changed isn't summarised again.
struct RecallSummary: Codable, Equatable {
    struct Point: Codable, Equatable, Identifiable {
        var text: String
        /// The line it came from, as the note has it (nil if the model's quote wasn't found).
        var source: String?
        /// Where that line is in the note's text (UTF-16).
        var location: Int?
        var length: Int?
        var id: String { text }
        var range: NSRange? { location.flatMap { location in length.map { NSRange(location: location, length: $0) } } }
    }

    var points: [Point]

    /// Whether this Mac can make summaries: Apple Intelligence is on and its model is ready.
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }
}

/// Makes and keeps summaries, one at a time.
@MainActor
final class RecallSummaries {
    static let shared = RecallSummaries()

    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Point/Summaries.json")
    private var saved: [String: RecallSummary]
    /// The most recently made last; past the limit the oldest go.
    private var order: [String]
    private static let limit = 500
    private var making: [String: Task<RecallSummary?, Never>] = [:]

    private struct Saved: Codable {
        var summaries: [String: RecallSummary]
        var order: [String]
    }

    private init() {
        let loaded = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        saved = loaded?.summaries ?? [:]
        order = loaded?.order ?? []
    }

    /// The summary already made of this text, if any.
    func saved(for text: String) -> RecallSummary? { saved[Self.key(text)] }

    /// The summary of a note's text, made if need be (some seconds); nil if Apple Intelligence
    /// isn't available, or there's too little to summarise.
    func summary(of text: String) async -> RecallSummary? {
        let key = Self.key(text)
        if let summary = saved[key] { return summary }
        guard RecallSummary.isAvailable else { return nil }
        let body = Self.body(of: text)
        guard body.split(whereSeparator: \.isWhitespace).count >= 25 else { return nil }
        let task = making[key] ?? Task { await Self.make(body: body, text: text) }
        making[key] = task
        let summary = await task.value
        making[key] = nil
        if let summary {
            saved[key] = summary
            order.removeAll { $0 == key }
            order.append(key)
            while order.count > Self.limit { saved[order.removeFirst()] = nil }
            save()
        }
        return summary
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Saved(summaries: saved, order: order)) { try? data.write(to: file, options: .atomic) }
    }

    private static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The text below the properties, cut to what the model can take.
    private static func body(of text: String) -> String {
        let ns = text as NSString
        let start = RecallHighlights.bodyStart(of: text)
        let body = ns.substring(from: start)
        return body.count > 9000 ? String(body.prefix(9000)) : body
    }

    @Generable
    struct Made {
        @Guide(description: "Up to 5 points worth remembering before the next meeting, most important first: what was decided or agreed, what someone will do, open questions, important news. Skip small talk and agenda items that weren't discussed.", .maximumCount(5))
        var points: [MadePoint]
    }

    @Generable
    struct MadePoint {
        @Guide(description: "The point, in one short plain sentence (under 20 words), in the note's own words where possible.")
        var text: String
        @Guide(description: "The line of the notes this point comes from, copied exactly.")
        var source: String
    }

    private nonisolated static func make(body: String, text: String) async -> RecallSummary? {
        let session = LanguageModelSession(instructions: """
            You read someone's own notes from a meeting and pick out what they'd want to remember \
            before meeting the same people again. Use only what the notes say; never invent names, \
            dates or decisions. The notes are terse and informal.
            """)
        guard let made = try? await session.respond(to: "Meeting notes:\n\n" + body, generating: Made.self,
                                                    options: GenerationOptions(temperature: 0.2)).content else { return nil }
        let ns = text as NSString
        let points = made.points.compactMap { point -> RecallSummary.Point? in
            let words = point.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return nil }
            // The quoted line, found in the note: its whole line.
            let quote = point.source.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-*• "))
            // The model sometimes joins a heading and its item ("Issues - Fix data at source"):
            // then the longest part that's in the note, else the quote's start.
            let parts = quote.components(separatedBy: CharacterSet(charactersIn: "-–/:")).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.count >= 12 }.sorted { $0.count > $1.count }
            var found = NSRange(location: NSNotFound, length: 0)
            for candidate in [quote] + parts + (quote.count > 30 ? [String(quote.prefix(30))] : []) where !candidate.isEmpty {
                found = ns.range(of: candidate, options: .caseInsensitive)
                if found.location != NSNotFound { break }
            }
            guard found.location != NSNotFound else { return RecallSummary.Point(text: words) }
            var line = ns.lineRange(for: found)
            while line.length > 0, let last = Unicode.Scalar(ns.character(at: NSMaxRange(line) - 1)), CharacterSet.newlines.contains(last) {
                line.length -= 1
            }
            let source = ns.substring(with: line).trimmingCharacters(in: .whitespaces)
            return RecallSummary.Point(text: words, source: source, location: line.location, length: line.length)
        }
        return points.isEmpty ? nil : RecallSummary(points: points)
    }
}
