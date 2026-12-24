import Foundation

/// The parts of an earlier note worth seeing again, found by rules rather than read whole: for a
/// meeting, what was agreed and what's still to do. Recall shows them for "last time", and
/// gathers what's still open across every earlier meeting with the same people.
///
/// The rules, in a note's text (below its properties, outside code blocks):
/// - **Open:** an unticked to-do, `- [ ] Send Sam the brief`. Ticked ones (`- [x]`) are done.
/// - **Marked:** a list item starting with a mark: `- ! Call Sam` is a to-do, `- ? Who signs it
///   off` a question to ask, `- ~ Draft the brief` in progress. One struck through is done.
/// - **Action:** each line under a heading that names next steps (with "next time", "next step",
///   "action", "follow up", "to do", "decision", "agreed", "outcome", "takeaway" or "blocker" in
///   it), as a Markdown heading, a line in bold, or a short line ending in a colon, until the
///   next heading.
/// - **Decision:** a line saying "agreed" or "decided" (not "nothing decided").
///
/// Each line is listed once, in the order it's written, without its list marker.
public struct RecallHighlights: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case open, action, decision
        /// `- !`, `- ?` and `- ~`.
        case marked, question, inProgress
    }

    public struct Line: Equatable, Sendable, Identifiable {
        public var text: String
        public var kind: Kind
        /// Where it is in the note's text (UTF-16), to open the note at it.
        public var range: NSRange
        public var id: Int { range.location }
    }

    public var lines: [Line]

    public var isEmpty: Bool { lines.isEmpty }
    public var open: [Line] { lines.filter { $0.kind == .open } }

    /// What's worth seeing again in a note's text.
    public init(text: String) {
        var lines: [Line] = []
        var seen = Set<String>()
        var inActions = false
        var inCode = false
        let ns = text as NSString
        var location = Self.bodyStart(of: text)
        while location < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(lineRange)
            var line = ns.substring(with: lineRange)
            while line.hasSuffix("\n") || line.hasSuffix("\r") { line.removeLast() }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inCode.toggle(); continue }
            if inCode || trimmed.isEmpty { continue }
            if let heading = Self.heading(trimmed) {
                inActions = Self.namesActions(heading)
                continue
            }
            let range = NSRange(location: lineRange.location, length: (line as NSString).length)
            func add(_ text: String, _ kind: Kind) {
                let text = text.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, seen.insert(Self.normalised(text)).inserted else { return }
                lines.append(Line(text: text, kind: kind, range: range))
            }
            if let task = Self.task(trimmed) {
                // Its mark, if it has one too, says no more than the box does.
                if !task.done { add(Self.mark(task.text)?.text ?? task.text, .open) }
                continue
            }
            if trimmed != Self.withoutMarker(trimmed), let marked = Self.mark(Self.withoutMarker(trimmed)) {
                if !(marked.text.hasPrefix("~~") && marked.text.hasSuffix("~~")) { add(marked.text, marked.kind) }
                continue
            }
            let plain = Self.withoutMarker(trimmed)
            // An empty bullet, or a rule: nothing to show.
            if plain.allSatisfy({ "-*+_=".contains($0) || $0 == " " }) { continue }
            if inActions {
                add(plain, .action)
            } else if Self.saysDecided(plain) {
                add(plain, .decision)
            }
        }
        self.lines = lines
    }

    public init(lines: [Line]) {
        self.lines = lines
    }

    // MARK: Still open

    /// An open item from an earlier note.
    public struct Carried: Equatable, Sendable, Identifiable {
        public var noteID: String
        public var line: Line
        public var id: String { noteID + "#\(line.range.location)" }
    }

    /// How many of the newest notes marks are carried from: unlike a to-do's box, a mark
    /// (`- !`) is never ticked, so an old one says little about what's open now.
    public static let marksReach = 3

    /// What's open across earlier notes, given newest first: each once (as it was last
    /// written), newest first. To-dos from all of them; marks from the newest few.
    public static func stillOpen(in notes: [(id: String, text: String)]) -> [Carried] {
        var seen = Set<String>()
        var carried: [Carried] = []
        for (index, note) in notes.enumerated() {
            let kinds: Set<Kind> = index < marksReach ? [.open, .marked, .question, .inProgress] : [.open]
            for line in RecallHighlights(text: note.text).lines where kinds.contains(line.kind) && seen.insert(normalised(line.text)).inserted {
                carried.append(Carried(noteID: note.id, line: line))
            }
        }
        return carried
    }

    // MARK: Reading lines

    /// Where the text starts below its properties.
    public static func bodyStart(of text: String) -> Int {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else { return 0 }
        let ns = text as NSString
        let end = ns.range(of: "\n---", options: [], range: NSRange(location: 3, length: ns.length - 3))
        guard end.location != NSNotFound else { return 0 }
        return NSMaxRange(ns.lineRange(for: NSRange(location: end.location + 1, length: 0)))
    }

    /// A heading's words: `## Next time`, `**Actions**`, `Actions:` (a short line); nil if it isn't one.
    static func heading(_ line: String) -> String? {
        if line.hasPrefix("#") {
            let words = line.drop { $0 == "#" }
            guard words.first == " " else { return nil }
            return words.trimmingCharacters(in: .whitespaces)
        }
        if line.hasPrefix("**"), line.hasSuffix("**") || line.hasSuffix("**:"), line.count > 4 {
            let inner = line.dropFirst(2).replacingOccurrences(of: "**:", with: "").replacingOccurrences(of: "**", with: "")
            return inner.contains("**") ? nil : inner.trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        }
        if line.hasSuffix(":"), !line.hasPrefix("-"), !line.hasPrefix("*"), line.split(separator: " ").count <= 4 {
            return String(line.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// Words in a heading that name next steps: "Follow-up and next steps", "Action items",
    /// "For next time", "Blockers or concerns".
    private static let actionWords = ["next time", "next step", "action", "follow up", "follow-up", "followup", "to do", "to-do",
                                      "todo", "decision", "decided", "agreed", "outcome", "takeaway", "blocker"]

    static func namesActions(_ heading: String) -> Bool {
        let words = heading.lowercased()
        return actionWords.contains { words.contains($0) }
    }

    /// `- [ ] text`, `* [x] text`, `1. [ ] text`: whether it's ticked, and its text.
    static func task(_ line: String) -> (done: Bool, text: String)? {
        guard let match = line.range(of: #"^(?:[-*+]|\d+[.)])\s+\[([ xX])\]\s*"#, options: .regularExpression) else { return nil }
        let marker = line[match].lowercased()
        return (marker.contains("[x]"), String(line[match.upperBound...]))
    }

    /// `! text`, `? text` or `~ text`, as a list item says it: what it marks, and its text.
    static func mark(_ item: String) -> (kind: Kind, text: String)? {
        let kinds: [Character: Kind] = ["!": .marked, "?": .question, "~": .inProgress]
        guard let first = item.first, let kind = kinds[first], item.dropFirst().first == " " else { return nil }
        let text = item.dropFirst().trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (kind, text)
    }

    /// A list item's text without its marker (`- `, `* `, `1. `), or the line as it is.
    static func withoutMarker(_ line: String) -> String {
        guard let match = line.range(of: #"^(?:[-*+]|\d+[.)])\s+"#, options: .regularExpression) else { return line }
        return String(line[match.upperBound...])
    }

    /// Says something was agreed or decided, and not that it wasn't ("nothing decided yet",
    /// "not agreed", "to be decided").
    static func saysDecided(_ line: String) -> Bool {
        // A question asks whether it was: "Have we decided…?"
        guard !line.trimmingCharacters(in: .whitespaces).hasSuffix("?"),
              line.range(of: #"\b(agreed|decided)\b"#, options: [.regularExpression, .caseInsensitive]) != nil else { return false }
        let negated = #"\b(not|nothing|never|no|neither|nor|be|isn't|wasn't|hasn't|haven't|weren't|aren't)\b[\w\s,]{0,20}\b(agreed|decided)\b"#
        return line.range(of: negated, options: [.regularExpression, .caseInsensitive]) == nil
    }

    /// For telling the same item apart from another: lower case, no punctuation or spaces at its ends.
    static func normalised(_ text: String) -> String {
        text.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
    }
}
