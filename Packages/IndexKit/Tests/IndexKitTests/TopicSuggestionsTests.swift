import Foundation
import Testing
import VaultKit
@testable import IndexKit

struct TopicSuggestionsTests {
    /// Notes in a folder of their own, indexed.
    private func index(_ texts: [String: String]) async throws -> SearchIndex {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, text) in texts { try text.write(to: folder.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
        let index = try SearchIndex(url: nil)
        _ = try await index.update(notes: VaultScanner.scan(folder))
        return index
    }

    private func vault() async throws -> SearchIndex {
        var texts: [String: String] = [:]
        for n in 1...4 {
            texts["2026-12-0\(n) - Tenants group"] = "---\ntype: Meeting\ntopics:\n  - \"[[Housing]]\"\n---\nTenancy, rent arrears and repairs, visit \(n)"
            texts["2026-12-0\(n) - Kitchen"] = "---\ntype: Meeting\ntopics:\n  - \"[[Baking]]\"\n---\nSourdough, flour and ovens, batch \(n)"
            texts["2026-12-0\(n)"] = "---\ntype: Daily note\n---\nWalked, and read about rent"
        }
        texts["Rare"] = "---\ntype: Meeting\ntopics:\n  - \"[[Once]]\"\n---\nTenancy, rent arrears and repairs"
        return try await index(texts)
    }

    @Test func fromTheLikestNotes() async throws {
        let index = try await vault()
        let found = try await index.topicSuggestions(for: "Rent arrears again, and repairs to a tenancy", title: "Catch-up", of: "New.md")
        #expect(found.map(\.value) == ["[[Housing]]"])
        #expect(found.first.map { $0.notes == 4 && $0.score >= TopicSuggestion.sure } == true)
        // From the title alone, as a meeting that comes round again starts.
        let titled = try await index.topicSuggestions(for: "", title: "2026-12-22 - Kitchen", of: "New.md")
        #expect(titled.map(\.name) == ["Baking"])
        // Not one it has, whatever its case; nor for words no note shares.
        #expect(try await index.topicSuggestions(for: "Rent arrears", title: "", of: "New.md", having: ["housing"]).isEmpty)
        #expect(try await index.topicSuggestions(for: "Astronomy", title: "Telescopes", of: "New.md").isEmpty)
        #expect(try await index.topicSuggestions(for: "", title: "2026-12-22", of: "New.md").isEmpty)
    }

    @Test func whichTypesHaveTopics() async throws {
        let index = try await vault()
        #expect(try await index.usesTopics(type: "meeting", typeProperty: "Type"))
        #expect(try await !index.usesTopics(type: "Daily note", typeProperty: "type"))
        #expect(try await !index.usesTopics(type: "", typeProperty: "type"))
    }

    @Test func namingATopicCounts() {
        let known = ["org design": (value: "[[Org design]]", name: "Org design", count: 5), "design": (value: "[[Design]]", name: "Design", count: 2)]
        let alike = [(score: 0.3, topics: ["org design", "design"]), (score: 0.7, topics: [])]
        func names(_ title: String, _ body: String = "") -> [String] {
            TopicSuggestion.rank(alike, title: title, body: body, known: known, excluding: []).map(\.name)
        }
        #expect(names("Teams") == [])
        #expect(names("Teams", "On org design.") == ["Org design"])
        #expect(names("Reorg designs") == []) // Whole words only.
        #expect(TopicSuggestion.rank(alike, title: "Teams", body: "Org design", known: known, excluding: ["org design"]).isEmpty)
        #expect(names("Org design") == []) // The topic's own note.
    }

    /// How often it's right on a real vault (read-only): each note's topics hidden, then
    /// compared with what's suggested. Opt in with
    /// `IMPRINT_INDEX_VAULT=/path/to/vault swift test -c release --filter TopicSuggestionsTests`.
    @Test(.enabled(if: VaultIndexBenchmark.vaultPath != nil))
    func howOftenRight() async throws {
        let notes = try VaultScanner.scan(URL(fileURLWithPath: VaultIndexBenchmark.vaultPath!))
        let index = try SearchIndex(url: nil)
        _ = try await index.update(notes: notes)
        let topics = try await index.propertyValues(named: ["topics"]).compactMapValues { $0["topics"]?.compactMap { Recall.personName($0)?.lowercased() } }
        let sample = notes.filter { topics[$0.id] != nil }.enumerated().filter { $0.offset % 8 == 0 }.map(\.element)
        for titleOnly in [false, true] {
            // Several at once, each note once.
            typealias Outcome = (own: [String], found: [TopicSuggestion], ms: Double)
            let outcomes = try await withThrowingTaskGroup(of: [Outcome].self) { group in
                for part in 0..<4 {
                    group.addTask {
                        var outcomes: [Outcome] = []
                        for note in sample.enumerated().filter({ $0.offset % 4 == part }).map(\.element) {
                            let text = try NoteReader.read(contentsOf: note.url)
                            let body = titleOnly ? "" : (text as NSString).substring(from: RecallHighlights.bodyStart(of: text))
                            let start = Date()
                            let found = try await index.topicSuggestions(for: body, title: note.title, of: note.id)
                            outcomes.append((topics[note.id]!, found, Date().timeIntervalSince(start) * 1000))
                        }
                        return outcomes
                    }
                }
                return try await group.reduce(into: []) { $0 += $1 }
            }
            for (least, most) in [(0.5, 2), (TopicSuggestion.sure, 2), (0.6, 2), (TopicSuggestion.likely, 4)] {
                let given = outcomes.map { outcome in (outcome.own, outcome.found.filter { $0.score >= least }.prefix(most)) }
                let right = given.reduce(0) { sum, each in sum + each.1.filter { each.0.contains($0.id) }.count }
                print("TOPICS \(titleOnly ? "title alone" : "whole note") from \(least): \(right * 100 / max(given.reduce(0) { $0 + $1.1.count }, 1))% right, "
                    + "\(given.filter { !$0.1.isEmpty }.count * 100 / sample.count)% of \(sample.count) notes given any")
            }
            let times = outcomes.map(\.ms).sorted()
            print("TOPICS took \(Int(times[times.count / 2])) ms usually, \(Int(times[times.count * 95 / 100])) ms at the 95th")
        }
    }
}
