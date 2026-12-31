import Foundation
import Testing
@testable import IndexKit
import VaultKit

/// Times filtering on a big made-up vault: 10,000 notes, 400 tags nested four deep. Opt in with
/// `POINT_FILTER_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter FilterBenchmark`.
struct FilterBenchmark {
    static let isOn = ProcessInfo.processInfo.environment["POINT_FILTER_BENCHMARK"] != nil

    static func vault(_ count: Int = 10_000) async throws -> (NoteFiltering, SearchIndex) {
        var tree = TopicTree(topics: Dictionary(uniqueKeysWithValues: (0..<400).map { ("tag-\($0)", .init(partOf: $0 < 5 ? nil : "tag-\($0 / 5)")) }))
        tree.put("tag-5", in: "tag-1")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FilterBenchmark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var tags: [Note.ID: [String]] = [:]
        for folder in 0..<20 { try FileManager.default.createDirectory(at: root.appendingPathComponent("Folder \(folder)"), withIntermediateDirectories: true) }
        for n in 0..<count {
            let id = "Folder \(n % 20)/Note \(n).md"
            tags[id] = ["tag-\(n * 7 % 400)", "tag-\(n * 13 % 397)", "tag-\(n % 50)"]
            let text = "---\ntags: [\(tags[id]!.joined(separator: ", "))]\nstatus: \(["draft", "idea", "done"][n % 3])\ntype: \(["Meeting", "Recipe", "Log", "Idea"][n % 4])\n---\n"
                + String(repeating: "Some words about soup number \(n % 90) and bread. ", count: 12)
            try Data(text.utf8).write(to: root.appendingPathComponent(id))
        }
        let notes = try VaultScanner.scan(root)
        let index = try SearchIndex(url: nil)
        try await index.update(notes: notes)
        return (NoteFiltering(notes: notes, terms: FilterTerms(), tagsByNote: tags, vocabulary: .init(properties: ["tags", "status", "type"], tree: tree)), index)
    }

    static let cases: [(name: String, terms: [String], typed: String)] = [
        ("nothing picked", [], ""), ("a tag, any", ["tags=tag-1"], ""), ("a deep tag, any", ["tags=tag-130", "status=draft"], ""),
        ("two tags, all", ["tags=tag-1", "tags=tag-12", "all:tags"], ""), ("a deep tag, all", ["tags=tag-130", "all:tags"], ""),
        ("a tag and words", ["tags=tag-1"], "soup bread"),
    ]

    static func median(_ times: Int = 9, _ work: () async -> Void) async -> Double {
        var all: [Double] = []
        for _ in 0..<times { let start = Date(); await work(); all.append(Date().timeIntervalSince(start) * 1000) }
        return all.sorted()[times / 2]
    }

    @Test(.enabled(if: isOn))
    func filtering() async throws {
        var (filtering, index) = try await Self.vault()
        for (name, terms, typed) in Self.cases {
            (filtering.terms, filtering.typed) = (FilterTerms(terms), typed)
            let asked = filtering, tree = filtering.vocabulary.tree
            let left = await Self.median { _ = await asked.left(in: index) }
            let choices = await Self.median { _ = await asked.choices(of: "tags", in: index) }
            let found = try #require(await asked.choices(of: "tags", in: index))
            let rows = await Self.median { _ = found.rows(besides: asked.terms, tree: tree) }
            let pick = await Self.median { var terms = asked.terms; terms.pick("tag-131", of: "tags", adding: true, tree: tree) }
            print("FILTER \(name): notes \(left.formatted(.number.precision(.fractionLength(1)))) ms, choices \(choices.formatted(.number.precision(.fractionLength(1)))) ms, rows \(rows.formatted(.number.precision(.fractionLength(2)))) ms, pick \(pick.formatted(.number.precision(.fractionLength(3)))) ms")
        }
    }
}
