import Foundation
import MarkdownKit

public enum RelatedLabels {
    /// What a line is, under it: decisions and to-dos say so; lines under a next-steps heading
    /// need nothing.
    public static func label(_ kind: RecallHighlights.Kind) -> String? {
        switch kind {
        case .open, .marked: "To do"
        case .question: "Question"
        case .inProgress: "In progress"
        case .decision: "Decided"
        case .action: nil
        }
    }

    /// Where an open item is from, and what it is if not a to-do: "From 3 December · Question".
    public static func from(_ from: String?, _ kind: RecallHighlights.Kind) -> String? {
        let what = kind == .question || kind == .inProgress ? label(kind) : nil
        let parts = [from, what].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A line from another note as it's shown, without its Markdown: "Book it with Sam Lee", not
    /// "Book it with [[Sam Lee]]".
    public static func shown(_ line: String) -> String { PlainText.strippingMarkers(from: line).trimmingCharacters(in: .whitespaces) }

    public static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
