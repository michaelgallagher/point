import Foundation
import MarkdownKit
import VaultKit

extension ListDefinition {
    /// A note's text with its lists, in its properties or in `list` blocks, naming a folder by
    /// its new path once it's moved. Everything else stays as it's written; nil if no list names it.
    public static func moving(_ move: FolderMove, in text: String) -> String? {
        var replacements: [(range: NSRange, text: String)] = []
        for property in Frontmatter.parse(text)?.properties ?? [] {
            if let new = moving(move, property, key: property.key.lowercased()) { replacements.append((property.range, new)) }
        }
        let ns = text as NSString
        for token in MarkdownParser.parse(text) {
            guard case .codeBlock(let language) = token.kind, language == blockLanguage else { continue }
            // Its body: the lines between the fences.
            let first = ns.lineRange(for: NSRange(location: token.range.location, length: 0))
            guard NSMaxRange(first) < NSMaxRange(token.range) else { continue }
            let last = ns.lineRange(for: NSRange(location: NSMaxRange(token.range) - 1, length: 0))
            let body = NSRange(location: NSMaxRange(first), length: max(0, last.location - NSMaxRange(first)))
            let written = ns.substring(with: body)
            let opening = (wrapped("") as NSString).range(of: "\n").location + 1 // `---`, before the body in `wrapped`.
            for property in blockProperties(written) ?? [] {
                guard let key = blockKeys[property.key.lowercased()], let new = moving(move, property, key: key) else { continue }
                replacements.append((NSRange(location: body.location + property.range.location - opening, length: property.range.length), new))
            }
        }
        guard !replacements.isEmpty else { return nil }
        let result = NSMutableString(string: text)
        for (range, new) in replacements.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: range, with: new)
        }
        return result as String
    }

    /// A list's property with the folder's new path in it; nil if it doesn't name the folder.
    private static func moving(_ move: FolderMove, _ property: Frontmatter.Property, key: String) -> String? {
        /// `Work`, `/Work/` or `[[Work]]`, written the same way.
        func moved(_ written: String) -> String? {
            let name = folderName(written)
            guard let new = move.path(name), new != name, let range = written.range(of: name) else { return nil }
            return written.replacingCharacters(in: range, with: new)
        }
        let values = property.values.map { value -> String in
            switch key {
            case Key.from: return moved(value) ?? value
            case Key.conditions:
                // `folder is Work`: the folder's at the end.
                guard let condition = ListCondition(parsing: value), field(named: condition.subject) == .folder,
                      [.is, .isNot, .contains].contains(condition.op), let new = moved(condition.value),
                      let range = value.range(of: condition.value, options: .backwards) else { return value }
                return value.replacingCharacters(in: range, with: new)
            default: return value
            }
        }
        return values == property.values ? nil : VaultChanges.rewritten(property, values: values)
    }
}
